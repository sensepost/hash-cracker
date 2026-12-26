#!/usr/bin/env python3
"""Create and update reproducible hash-cracker campaign manifests."""

from __future__ import annotations

import argparse
import datetime as dt
import fcntl
import hashlib
import json
import os
import re
import shlex
import shutil
import sys
import tempfile
import time
from pathlib import Path


SCHEMA_VERSION = "2"
LEGACY_SCHEMA_VERSION = "1"
SAFE_COMPONENT = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
FINGERPRINT_SEGMENT_MAX = 64
# Settings that finished campaigns of older versions did not record.
ADDED_RUNTIME = ("fingerprint_segment_max", "hashcat_args", "mask_speed", "mask_seconds")
LEGACY_TEMPFILE_PREFIX = "hash-cracker-campaign-"
# Hashcat stopped early: quit, checkpoint, runtime limit, or finish.
RESUMABLE_EXIT_CODES = (2, 3, 4, 5)
NOT_PRESERVED = 3


class CampaignError(Exception):
    """An expected campaign validation or state error."""


def timestamp() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat()


def resolved_path(value: str) -> str:
    return str(Path(value).expanduser().resolve(strict=False))


def campaign_state_dir(manifest_path: str) -> Path:
    return Path(f"{Path(manifest_path).expanduser().resolve(strict=False)}.state")


def print_state_path(args: argparse.Namespace) -> None:
    print(campaign_state_dir(args.manifest))


def validate_export(args: argparse.Namespace) -> None:
    """Reserve the whole sidecar, including external aliases of existing files."""
    state = campaign_state_dir(args.manifest)
    output = Path(args.output).expanduser().resolve(strict=False)
    if path_within(output, state):
        raise CampaignError("stats export conflicts with campaign state")
    if output.exists() and state.exists():
        for entry in state.rglob("*"):
            if entry.is_file() and output.samefile(entry):
                raise CampaignError("stats export aliases protected campaign state")


def path_within(path: Path, root: Path) -> bool:
    try:
        path.resolve(strict=False).relative_to(root.resolve(strict=False))
    except ValueError:
        return False
    return True


def validate_component(value: object, label: str) -> None:
    if not isinstance(value, str) or not value or not SAFE_COMPONENT.fullmatch(value):
        raise CampaignError(f"campaign manifest has an invalid {label}")


def validate_state_path(
    value: object, label: str, root: Path, *, allow_root: bool = False
) -> Path:
    if not isinstance(value, str) or not value:
        raise CampaignError(f"campaign manifest has an invalid {label}")
    candidate = Path(value).expanduser()
    if not candidate.is_absolute() or candidate.is_symlink():
        raise CampaignError(f"campaign manifest {label} escapes private state")
    resolved = candidate.resolve(strict=False)
    resolved_root = root.resolve(strict=False)
    if not path_within(resolved, resolved_root) or (
        not allow_root and resolved == resolved_root
    ):
        raise CampaignError(f"campaign manifest {label} escapes private state")
    return resolved


def validate_legacy_temp_path(value: object, label: str) -> Path:
    if not isinstance(value, str) or not value:
        raise CampaignError(f"campaign manifest has an invalid {label}")
    candidate = Path(value).expanduser()
    if (
        not candidate.is_absolute()
        or candidate.is_symlink()
        or not candidate.name.startswith(LEGACY_TEMPFILE_PREFIX)
    ):
        raise CampaignError(f"campaign manifest {label} is not a generated legacy input")
    resolved = candidate.resolve(strict=False)
    if not path_within(resolved, Path(tempfile.gettempdir())):
        raise CampaignError(f"campaign manifest {label} is outside the temporary root")
    if resolved.exists():
        try:
            metadata = resolved.stat()
        except OSError as error:
            raise CampaignError(f"campaign manifest cannot inspect {label}") from error
        if not resolved.is_file() or metadata.st_uid != os.geteuid():
            raise CampaignError(f"campaign manifest {label} is not a private file")
    return resolved


def validate_manifest_state(manifest_path: str, manifest: dict) -> None:
    """Reject manifest-controlled paths that could escape campaign state."""
    state_dir = campaign_state_dir(manifest_path)
    if state_dir.is_symlink() or (state_dir.exists() and not state_dir.is_dir()):
        raise CampaignError("campaign state directory is not a private directory")

    campaign = manifest["campaign"]
    validate_component(campaign.get("session_prefix"), "session prefix")
    workspace = campaign.get("workspace")
    workspace_root = None
    if workspace is not None:
        workspace_root = validate_state_path(
            workspace, "artifact workspace", state_dir
        )

    for step in manifest["steps"]:
        validate_component(step["id"], "step id")
        generated = step.get("generated_inputs", [])
        if not isinstance(generated, list):
            raise CampaignError("campaign step has invalid generated inputs")
        seen = set()
        for item in generated:
            if not isinstance(item, dict) or not re.fullmatch(
                r"[0-9a-f]{64}", str(item.get("sha256", ""))
            ):
                raise CampaignError("campaign step has invalid generated input digest")
            value = item.get("path")
            if workspace_root is not None:
                validate_state_path(value, "generated input", workspace_root)
            else:
                validate_legacy_temp_path(value, "generated input")
            if value in seen:
                raise CampaignError("campaign step has duplicate generated inputs")
            seen.add(value)
        pending_cleanup = step.get("pending_cleanup", [])
        if not isinstance(pending_cleanup, list):
            raise CampaignError("campaign step has invalid pending cleanup")
        for value in pending_cleanup:
            if workspace_root is not None:
                validate_state_path(value, "pending cleanup", workspace_root)
            else:
                validate_legacy_temp_path(value, "pending cleanup")
        for command in step["commands"]:
            for field in ("argv", "executed_argv"):
                value = command.get(field)
                if value is not None and (
                    not isinstance(value, list)
                    or not all(isinstance(argument, str) for argument in value)
                ):
                    raise CampaignError(
                        f"campaign command has invalid {field}: {step['id']}"
                    )

            session = command.get("session")
            if session is not None:
                validate_component(session, "command session")

            restore_file = command.get("restore_file")
            if restore_file is not None:
                restore_path = validate_state_path(
                    restore_file, "restore file", state_dir
                )
                if session is not None:
                    expected_restore = (state_dir / f"{session}.restore").resolve(
                        strict=False
                    )
                    if restore_path != expected_restore:
                        raise CampaignError(
                            "campaign manifest restore file does not match its session"
                        )

            preserved_inputs = command.get("preserved_inputs")
            if not isinstance(preserved_inputs, list) or not all(
                isinstance(value, str) for value in preserved_inputs
            ):
                raise CampaignError(
                    f"campaign command has invalid preserved inputs: {step['id']}"
                )
            for value in preserved_inputs:
                if workspace_root is not None:
                    validate_state_path(
                        value, "preserved input", workspace_root
                    )
                else:
                    validate_legacy_temp_path(value, "preserved input")

            attempt_outcomes = command.get("attempt_outcomes", [])
            if not isinstance(attempt_outcomes, list):
                raise CampaignError(
                    f"campaign command has invalid attempt outcomes: {step['id']}"
                )
            seen_attempts = set()
            for outcome in attempt_outcomes:
                if not isinstance(outcome, dict):
                    raise CampaignError(
                        f"campaign command has invalid attempt outcome: {step['id']}"
                    )
                attempt = outcome.get("attempt")
                session_id = outcome.get("session")
                if (
                    not isinstance(attempt, int)
                    or isinstance(attempt, bool)
                    or attempt < 1
                    or not isinstance(session_id, str)
                ):
                    raise CampaignError(
                        f"campaign command has invalid attempt identity: {step['id']}"
                    )
                validate_component(session_id, "attempt session")
                identity = (attempt, session_id)
                if identity in seen_attempts:
                    raise CampaignError(
                        f"campaign command has duplicate attempt outcomes: {step['id']}"
                    )
                seen_attempts.add(identity)
                if outcome.get("outcome") not in (
                    "running",
                    "completed",
                    "failed",
                    "unknown",
                ):
                    raise CampaignError(
                        f"campaign command has invalid attempt outcome state: {step['id']}"
                    )
                for field in ("started_at", "finished_at", "detected_at"):
                    value = outcome.get(field)
                    if value is not None and not isinstance(value, str):
                        raise CampaignError(
                            f"campaign command has invalid attempt timestamp: {step['id']}"
                        )
                for field in ("exit_code", "duration_seconds"):
                    value = outcome.get(field)
                    if value is not None and (
                        not isinstance(value, int) or isinstance(value, bool)
                    ):
                        raise CampaignError(
                            f"campaign command has invalid attempt {field}: {step['id']}"
                        )
                digest = outcome.get("argv_sha256")
                if digest is not None and not re.fullmatch(r"[0-9a-f]{64}", str(digest)):
                    raise CampaignError(
                        f"campaign command has invalid attempt argv fingerprint: {step['id']}"
                    )


def ensure_private_directory(path: Path) -> None:
    """Create or tighten a directory used for private campaign state."""
    if path.is_symlink():
        raise CampaignError(f"private campaign directory is a symlink: {path}")
    try:
        path.mkdir(parents=True, exist_ok=True, mode=0o700)
        if path.is_symlink() or not path.is_dir():
            raise CampaignError(f"private campaign path is not a directory: {path}")
        if path.stat().st_uid != os.geteuid():
            raise CampaignError(f"private campaign directory is not user-owned: {path}")
        path.chmod(0o700)
    except OSError as error:
        raise CampaignError(
            f"unable to secure private campaign directory {path}: {error}"
        ) from error


def resolved_executable(value: str) -> str:
    candidate = value
    if os.sep not in value:
        candidate = shutil.which(value) or value
    return resolved_path(candidate)


def file_fingerprint(value: str) -> str:
    path = Path(value)
    if not path.is_file():
        return "missing"

    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def normalize_fingerprint_segment_max(value: object, label: str) -> str:
    """Return a bounded positive decimal value without interpreting octal."""
    if not isinstance(value, str) or not re.fullmatch(r"[0-9]+", value):
        raise CampaignError(
            f"{label} must be a decimal integer from 1 to {FINGERPRINT_SEGMENT_MAX}"
        )
    normalized = value.lstrip("0") or "0"
    maximum = str(FINGERPRINT_SEGMENT_MAX)
    if normalized == "0" or len(normalized) > len(maximum) or (
        len(normalized) == len(maximum) and normalized > maximum
    ):
        raise CampaignError(
            f"{label} must be a decimal integer from 1 to {FINGERPRINT_SEGMENT_MAX}"
        )
    return normalized


def argv_fingerprint(argv: list[str]) -> str:
    """Fingerprint an argv vector without copying its values into attempt history."""
    return hashlib.sha256(b"\0".join(value.encode("utf-8") for value in argv)).hexdigest()


def load_manifest(path: str) -> dict:
    manifest_path = Path(path)
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise CampaignError(f"cannot read manifest {path}: {error}") from error

    if not isinstance(manifest, dict):
        raise CampaignError("campaign manifest must contain a JSON object")
    if manifest.get("schema_version") not in (LEGACY_SCHEMA_VERSION, SCHEMA_VERSION):
        raise CampaignError(
            f"unsupported campaign schema: {manifest.get('schema_version', 'missing')}"
        )
    if not isinstance(manifest.get("steps"), list) or not manifest["steps"]:
        raise CampaignError("campaign manifest has no steps")
    for field in ("inputs", "runtime"):
        if not isinstance(manifest.get(field), dict):
            raise CampaignError(f"campaign manifest has invalid {field}")
    campaign = manifest.setdefault("campaign", {})
    if not isinstance(campaign, dict):
        raise CampaignError("campaign manifest has invalid campaign metadata")
    campaign.setdefault(
        "session_prefix",
        f"hc-{hashlib.sha256(resolved_path(path).encode()).hexdigest()[:12]}",
    )
    for step in manifest["steps"]:
        if not isinstance(step, dict):
            raise CampaignError("campaign manifest contains an invalid step")
        for field in ("id", "job", "name"):
            if field not in step:
                raise CampaignError(f"campaign step is missing '{field}'")
        step.setdefault("commands", [])
        step.setdefault("executed_commands", [])
        step.setdefault("current_command", None)
        if not isinstance(step["commands"], list):
            raise CampaignError(f"campaign step has invalid commands: {step['id']}")
        if not isinstance(step["executed_commands"], list):
            raise CampaignError(
                f"campaign step has invalid executed commands: {step['id']}"
            )
        for command in step["commands"]:
            if not isinstance(command, dict):
                raise CampaignError(
                    f"campaign step has an invalid command: {step['id']}"
                )
            command.setdefault("state", "pending")
            command.setdefault("session", None)
            command.setdefault("restore_file", None)
            command.setdefault("attempts", 0)
            command.setdefault("exit_code", None)
            command.setdefault("started_at", None)
            command.setdefault("finished_at", None)
            command.setdefault("duration_seconds", None)
            command.setdefault("executed_preview", None)
            command.setdefault("executed_argv", None)
            command.setdefault("preserved_inputs", [])
            command.setdefault("attempt_outcomes", [])
    validate_manifest_state(path, manifest)
    return manifest


def write_manifest(path: str, manifest: dict) -> None:
    destination = Path(path).expanduser().resolve(strict=False)
    destination.parent.mkdir(parents=True, exist_ok=True)
    manifest["schema_version"] = SCHEMA_VERSION
    manifest["updated_at"] = timestamp()

    temporary_path = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=destination.parent,
            prefix=f".{destination.name}.",
            suffix=".tmp",
            delete=False,
        ) as stream:
            temporary_path = Path(stream.name)
            json.dump(manifest, stream, indent=2)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary_path, destination)
        destination.chmod(0o600)
    finally:
        if temporary_path and temporary_path.exists():
            temporary_path.unlink()


def read_steps(path: str) -> list[dict]:
    steps = []
    for raw_line in Path(path).read_text(encoding="utf-8").splitlines():
        if not raw_line.strip():
            continue
        fields = raw_line.split("\t")
        if len(fields) != 4:
            raise CampaignError(f"invalid campaign step record: {raw_line}")
        step_id, job, name, processor = fields
        steps.append(
            {
                "id": step_id,
                "job": int(job),
                "name": name,
                "processor": processor,
                "commands": [],
                "executed_commands": [],
                "state": "pending",
                "attempts": 0,
                "exit_code": None,
                "started_at": None,
                "finished_at": None,
                "duration_seconds": None,
            }
        )
    if not steps:
        raise CampaignError("campaign plan contains no steps")
    return steps


def command_record(preview: str, argv: list[str] | None = None) -> dict:
    if argv is None:
        try:
            argv = shlex.split(preview)
        except ValueError as error:
            raise CampaignError(f"invalid campaign command preview: {error}") from error
    return {
        "preview": preview,
        "argv": list(argv),
        "state": "pending",
        "session": None,
        "restore_file": None,
        "attempts": 0,
        "exit_code": None,
        "started_at": None,
        "finished_at": None,
        "duration_seconds": None,
        "executed_preview": None,
        "executed_argv": None,
        "preserved_inputs": [],
        "attempt_outcomes": [],
    }


def read_commands(path: str) -> dict[str, list[dict]]:
    commands: dict[str, list[dict]] = {}
    for raw_line in Path(path).read_text(encoding="utf-8").splitlines():
        if not raw_line.strip():
            continue
        if raw_line.lstrip().startswith("{"):
            try:
                record = json.loads(raw_line)
                step_id = record["step_id"]
                preview = record["preview"]
                argv = record["argv"]
            except (KeyError, TypeError, json.JSONDecodeError) as error:
                raise CampaignError(
                    f"invalid campaign command record: {raw_line}"
                ) from error
            if not isinstance(step_id, str) or not isinstance(preview, str):
                raise CampaignError(f"invalid campaign command record: {raw_line}")
            if not isinstance(argv, list) or not all(
                isinstance(value, str) for value in argv
            ):
                raise CampaignError(f"invalid campaign command arguments: {raw_line}")
            commands.setdefault(step_id, []).append(command_record(preview, argv))
            continue
        try:
            step_id, preview = raw_line.split("\t", 1)
        except ValueError as error:
            raise CampaignError(f"invalid campaign command record: {raw_line}") from error
        commands.setdefault(step_id, []).append(command_record(preview))
    return commands


def command_history_key(command: dict) -> tuple:
    argv = command.get("argv")
    if isinstance(argv, list) and all(isinstance(value, str) for value in argv):
        stable_argv = tuple(
            value
            for value in argv
            if value not in ("--restore", "--restore-position")
            and not value.startswith("--session=")
            and not value.startswith("--restore-file-path=")
        )
        return ("argv", stable_argv)
    return ("preview", command.get("preview"))


def input_metadata(args: argparse.Namespace) -> dict:
    paths = {
        "config": args.config,
        "hashlist": args.hashlist,
        "wordlist": args.wordlist,
        "wordlist2": args.wordlist2,
    }
    for name, path in paths.items():
        if not Path(path).is_file():
            raise CampaignError(f"campaign input missing for {name}: {resolved_path(path)}")
    metadata = {
        name: {"path": resolved_path(path), "sha256": file_fingerprint(path)}
        for name, path in paths.items()
    }
    metadata["potfile"] = {"path": resolved_path(args.potfile), "mutable": True}
    return metadata


def runtime_metadata(args: argparse.Namespace) -> dict:
    runtime = {
        "hashcat": args.hashcat,
        "hashtype": args.hashtype,
        "machine": args.machine,
        "kernel": args.kernel,
        "loopback": args.loopback,
        "hwmon": args.hwmon,
        "showcracked": args.showcracked,
        "hashcat_args": args.hashcat_arg,
        "mask_speed": args.mask_speed,
        "mask_seconds": args.mask_seconds,
    }
    fingerprint_segment_max = getattr(args, "fingerprint_segment_max", None)
    if fingerprint_segment_max is not None:
        runtime["fingerprint_segment_max"] = normalize_fingerprint_segment_max(
            fingerprint_segment_max, "fingerprint_segment_max"
        )
    return runtime


def artifact_metadata(paths: list[str]) -> list[dict[str, str]]:
    artifacts = []
    seen = set()
    for value in paths:
        if not value:
            continue
        path = resolved_executable(value)
        if path in seen:
            continue
        seen.add(path)
        artifacts.append({"path": path, "sha256": file_fingerprint(path)})
    return artifacts


def validate_output_path(args: argparse.Namespace, artifacts: list[dict[str, str]]) -> None:
    output = resolved_path(args.output)
    protected = [args.config, args.hashlist, args.wordlist, args.wordlist2, args.potfile]
    protected.extend(item["path"] for item in artifacts)
    for path in protected:
        if output == resolved_path(path):
            raise CampaignError(
                f"campaign output conflicts with protected path: {output}"
            )


def require_new_output(args: argparse.Namespace) -> None:
    """Refuse to plan over an existing file. The caller holds the campaign lock."""
    output = resolved_path(args.output)
    if Path(output).exists():
        raise CampaignError(
            f"campaign output already exists: {output}; "
            "choose a new path, or continue that campaign with --resume"
        )


def create_manifest(args: argparse.Namespace) -> None:
    steps = read_steps(args.steps_file)
    commands = read_commands(args.commands_file)
    step_ids = {step["id"] for step in steps}
    unknown_commands = set(commands) - step_ids
    if unknown_commands:
        raise CampaignError(
            f"campaign commands contain unknown steps: {', '.join(sorted(unknown_commands))}"
        )
    for step in steps:
        step["commands"] = commands.get(step["id"], [])
        if not step["commands"]:
            raise CampaignError(f"campaign step has no recorded commands: {step['id']}")

    artifacts = artifact_metadata(getattr(args, "artifact", []))
    validate_output_path(args, artifacts)
    require_new_output(args)

    workspace = getattr(args, "workspace", None)
    if workspace:
        workspace_path = validate_state_path(
            workspace, "artifact workspace", campaign_state_dir(args.output)
        )
        ensure_private_directory(workspace_path)

    campaign_metadata = {
        "name": args.name,
        "kind": args.kind,
        "jobs": [step["job"] for step in steps],
        "session_prefix": (
            f"hc-{hashlib.sha256(resolved_path(args.output).encode()).hexdigest()[:12]}"
        ),
    }
    if workspace:
        campaign_metadata["workspace"] = resolved_path(workspace)

    manifest = {
        "schema_version": SCHEMA_VERSION,
        "release": args.release,
        "created_at": timestamp(),
        "updated_at": timestamp(),
        "status": "planned",
        "campaign": campaign_metadata,
        "inputs": input_metadata(args),
        "runtime": runtime_metadata(args),
        "artifacts": artifacts,
        "steps": steps,
    }
    write_manifest(args.output, manifest)
    print(f"Campaign plan written to {args.output}")
    print(f"Campaign: {args.name} | steps: {len(steps)} | status: planned")


def print_workspace(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    workspace = manifest.get("campaign", {}).get("workspace")
    if workspace is None:
        return
    if not isinstance(workspace, str) or not workspace:
        raise CampaignError("campaign manifest has an invalid artifact workspace")
    print(workspace)


def other_release_advice(manifest: dict, release: str) -> str:
    """Explain how to run a plan of another release. Empty if this release made it."""
    version = re.compile(r"v[0-9]+(\.[0-9]+)+")
    planned = version.match(str(manifest.get("release")))
    current = version.match(release)
    if not planned or not current or planned[0] == current[0]:
        return ""
    return (
        f"This campaign was planned by {planned[0]}, and only that version can run it. "
        f"You are using {current[0]}.\n"
        f"Create a new plan, or switch back with: git checkout {planned[0]}"
    )


def list_paths(paths: list[str]) -> str:
    more = f" and {len(paths) - 3} more" if len(paths) > 3 else ""
    return ", ".join(paths[:3]) + more


def validate_programs(manifest: dict, args: argparse.Namespace) -> None:
    """Refuse to run a plan with another release or other programs."""
    advice = other_release_advice(manifest, args.release)
    if advice:
        raise CampaignError(advice)
    expected_artifacts = manifest.get("artifacts")
    if expected_artifacts is not None:
        if not isinstance(expected_artifacts, list) or not expected_artifacts:
            raise CampaignError("campaign manifest has invalid artifact fingerprints")
        if any(
            not isinstance(artifact, dict)
            or not isinstance(artifact.get("path"), str)
            or not isinstance(artifact.get("sha256"), str)
            for artifact in expected_artifacts
        ):
            raise CampaignError("campaign manifest has invalid artifact fingerprints")
        current_artifacts = artifact_metadata(getattr(args, "artifact", []))
        expected_by_path = {
            artifact.get("path"): artifact for artifact in expected_artifacts
        }
        current_by_path = {artifact["path"]: artifact for artifact in current_artifacts}
        added = [path for path in current_by_path if path not in expected_by_path]
        missing = [path for path in expected_by_path if path not in current_by_path]
        changed = [
            path for path, artifact in current_by_path.items()
            if path not in added and artifact["sha256"] != expected_by_path[path]["sha256"]
        ]
        if added or missing:
            details = [
                f"{label}: {list_paths(paths)}"
                for label, paths in (("new", added), ("missing", missing)) if paths
            ]
            raise CampaignError(
                f"campaign artifact set changed ({'; '.join(details)}); "
                "undo this change or create a new plan"
            )
        if changed:
            raise CampaignError(
                f"campaign artifact changed: {list_paths(changed)}; "
                "undo this change or create a new plan"
            )


def validate_manifest(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    if incomplete_step(manifest) is not None:
        validate_programs(manifest, args)

    current_paths = {
        "config": args.config,
        "hashlist": args.hashlist,
        "wordlist": args.wordlist,
        "wordlist2": args.wordlist2,
    }
    for name, current_path in current_paths.items():
        if not Path(current_path).is_file():
            raise CampaignError(
                f"campaign input missing for {name}: {resolved_path(current_path)}"
            )
    for name, current_path in current_paths.items():
        expected = manifest["inputs"].get(name, {})
        current_resolved = resolved_path(current_path)
        if expected.get("path") != current_resolved:
            raise CampaignError(
                f"campaign input path changed for {name}: "
                f"expected {expected.get('path')}, got {current_resolved}"
            )
        current_digest = file_fingerprint(current_path)
        if expected.get("sha256") != current_digest:
            raise CampaignError(
                f"campaign input changed for {name}: {current_resolved}"
            )
    expected_runtime = manifest.get("runtime", {})
    for name, current_value in runtime_metadata(args).items():
        if name in ADDED_RUNTIME and name not in expected_runtime:
            continue
        expected_value = expected_runtime.get(name)
        if name == "fingerprint_segment_max":
            expected_value = normalize_fingerprint_segment_max(
                expected_value, "campaign manifest fingerprint_segment_max"
            )
        if expected_value != current_value:
            raise CampaignError(
                f"campaign runtime changed for {name}: "
                f"expected {expected_value!r}, got {current_value!r}"
            )

    expected_potfile = manifest["inputs"].get("potfile")
    if "potfile" in manifest["inputs"]:
        if (
            not isinstance(expected_potfile, dict)
            or not isinstance(expected_potfile.get("path"), str)
            or not expected_potfile.get("path")
            or expected_potfile.get("mutable") is not True
            or not Path(expected_potfile["path"]).is_absolute()
            or resolved_path(expected_potfile["path"]) != expected_potfile["path"]
        ):
            raise CampaignError("campaign manifest has invalid potfile identity")
        current_potfile = getattr(args, "potfile", None)
        if not isinstance(current_potfile, str) or not current_potfile:
            raise CampaignError("current campaign potfile path is missing")
        current_potfile_path = resolved_path(current_potfile)
        if expected_potfile["path"] != current_potfile_path:
            raise CampaignError(
                "campaign potfile path changed: "
                f"expected {expected_potfile['path']}, got {current_potfile_path}"
            )
    print(f"Campaign validated: {args.manifest}")


def incomplete_step(manifest: dict) -> int | None:
    """Return the index of the first step that has something left to run."""
    for index, step in enumerate(manifest["steps"]):
        if step.get("state") != "completed" or any(
            command.get("state") != "completed" for command in step["commands"]
        ):
            return index
    return None


def next_step(args: argparse.Namespace) -> int:
    manifest = load_manifest(args.manifest)
    index = incomplete_step(manifest)
    if index is None:
        return 2
    step = manifest["steps"][index]
    print(f"{index}|{step['id']}|{step['job']}|{step['name']}")
    return 0


def get_step(manifest: dict, index: int, step_id: str) -> dict:
    if not isinstance(index, int) or index < 0 or index >= len(manifest["steps"]):
        raise CampaignError(f"invalid campaign step index: {index}")
    step = manifest["steps"][index]
    if step["id"] != step_id:
        raise CampaignError(
            f"campaign step mismatch: expected {step['id']}, got {step_id}"
        )
    return step


def get_command(step: dict, command_index: int) -> dict:
    commands = step.get("commands")
    if (
        not isinstance(command_index, int)
        or command_index < 0
        or not isinstance(commands, list)
        or command_index >= len(commands)
    ):
        raise CampaignError(f"invalid campaign command index: {command_index}")
    return commands[command_index]


def ensure_current_attempt_outcome(command: dict) -> dict:
    """Find or add the outcome record for the command's current logical attempt."""
    attempt_number = command.get("attempts")
    session_id = command.get("session")
    if not isinstance(attempt_number, int) or attempt_number < 1 or not session_id:
        raise CampaignError("campaign command has no current attempt identity")
    outcomes = command.setdefault("attempt_outcomes", [])
    for outcome in reversed(outcomes):
        if outcome.get("attempt") == attempt_number and outcome.get("session") == session_id:
            return outcome
    outcome = {
        "attempt": attempt_number,
        "session": session_id,
        "started_at": command.get("started_at") or timestamp(),
        "finished_at": None,
        "detected_at": None,
        "outcome": "running",
        "exit_code": None,
        "duration_seconds": None,
        "argv_sha256": None,
    }
    outcomes.append(outcome)
    return outcome


def close_unknown_attempt(command: dict, detected_at: str) -> None:
    """Record an unclean running command with no recoverable checkpoint."""
    outcome = ensure_current_attempt_outcome(command)
    outcome.update(
        {
            "finished_at": None,
            "detected_at": detected_at,
            "outcome": "unknown",
            "exit_code": None,
            "duration_seconds": None,
        }
    )


def attempt_interruption_duration(command: dict, attempt: int, session_id: str) -> int:
    """Sum recorded native-stop durations for one logical attempt."""
    return sum(
        event["duration_seconds"]
        for event in command.get("interruptions", [])
        if event.get("attempt") == attempt
        and event.get("session") == session_id
        and isinstance(event.get("duration_seconds"), int)
        and not isinstance(event.get("duration_seconds"), bool)
    )


def require_accepted_checkpoint(command: dict, step_id: str, command_index: int) -> None:
    """Fail before changing state when an acknowledged native checkpoint vanished."""
    if command.get("state") != "interrupted":
        return
    if (
        command.get("exit_code") not in RESUMABLE_EXIT_CODES
        or not command.get("session")
        or not command.get("restore_file")
    ):
        raise CampaignError(
            "campaign has invalid paused-command checkpoint metadata "
            f"for {step_id} command {command_index}"
        )
    if not Path(command["restore_file"]).is_file():
        raise CampaignError(
            "campaign checkpoint is missing for explicitly paused command "
            f"{step_id} command {command_index}; restore the checkpoint or create a new plan"
        )


def require_running_attempt_metadata(
    command: dict, step_id: str, command_index: int
) -> None:
    """Reject malformed running records before replacing their recovery identity."""
    if command.get("state") != "running":
        return
    attempts = command.get("attempts")
    if (
        not command.get("session")
        or not command.get("restore_file")
        or not isinstance(attempts, int)
        or isinstance(attempts, bool)
        or attempts < 1
    ):
        raise CampaignError(
            "campaign has invalid running-command attempt metadata "
            f"for {step_id} command {command_index}"
        )


def cleanup_completed_command_artifacts(manifest_path: str, command: dict) -> None:
    """Remove recovery files after completion, leaving failed cleanup retryable."""
    ensure_private_directory(campaign_state_dir(manifest_path))
    paths = []
    restore_file = command.get("restore_file")
    if restore_file:
        paths.append(Path(restore_file))
    session_id = command.get("session")
    if session_id:
        paths.append(campaign_state_dir(manifest_path) / f"{session_id}.argv")
    for path in paths:
        try:
            path.unlink(missing_ok=True)
        except OSError as error:
            raise CampaignError(
                f"campaign command is completed but recovery cleanup failed for {path}: {error}"
            ) from error


def step_workspace_files(workspace: str, step_id: str) -> set[str]:
    """List the files of one step, including those that were never registered."""
    prefix = f"{step_id}-"
    files = set()
    for directory, subdirectories, names in os.walk(workspace):
        if directory == workspace:
            subdirectories[:] = [name for name in subdirectories if name.startswith(prefix)]
            names = [name for name in names if name.startswith(prefix)]
        paths = (os.path.join(directory, name) for name in names)
        files.update(path for path in paths if not os.path.islink(path))
    return files


def cleanup_completed_steps(manifest_path: str, manifest: dict) -> int:
    """Delete files of completed steps, keeping failed deletions in the manifest."""
    workspace_value = manifest.get("campaign", {}).get("workspace")
    pending_steps = []
    for step in manifest["steps"]:
        if step.get("state") != "completed":
            continue
        pending = set(step.get("pending_cleanup", []))
        if isinstance(workspace_value, str):
            pending |= step_workspace_files(workspace_value, step["id"])
        if pending:
            pending_steps.append((step, sorted(pending)))
    if not pending_steps:
        return 0
    workspace_root = (
        Path(workspace_value).resolve(strict=False)
        if isinstance(workspace_value, str)
        else None
    )
    removed = 0
    failures = []
    removable_directories = set()
    for step, pending in pending_steps:
        remaining = []
        for value in pending:
            path = Path(value)
            try:
                path.unlink(missing_ok=True)
            except OSError as error:
                remaining.append(value)
                failures.append(f"{value}: {error.strerror or error}")
                continue
            removed += 1
            if workspace_root is not None and path_within(path.parent, workspace_root):
                parent = path.parent.resolve(strict=False)
                while parent != workspace_root and path_within(parent, workspace_root):
                    removable_directories.add(parent)
                    parent = parent.parent
        step["pending_cleanup"] = remaining
    write_manifest(manifest_path, manifest)
    for directory in sorted(
        removable_directories, key=lambda item: len(item.parts), reverse=True
    ):
        try:
            directory.rmdir()
        except OSError:
            pass
    if failures:
        raise CampaignError(
            "campaign step is completed but its generated files could not be deleted; "
            f"fix the cause and use --resume to retry: {'; '.join(failures)}"
        )
    return removed


def retry_cleanup(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    workspace = manifest["campaign"].get("workspace")
    if workspace is not None and Path(workspace).is_dir():
        ensure_private_directory(Path(workspace))
    removed = cleanup_completed_steps(args.manifest, manifest)
    if removed:
        print(f"Deleted generated files left by completed steps: {removed}")


def mark_running(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)
    for index, command in enumerate(step["commands"]):
        require_running_attempt_metadata(command, step["id"], index)
        require_accepted_checkpoint(command, step["id"], index)
    step["state"] = "running"
    step["attempts"] = int(step.get("attempts", 0)) + 1
    step["started_at"] = timestamp()
    step["finished_at"] = None
    step["exit_code"] = None
    manifest["status"] = "running"
    write_manifest(args.manifest, manifest)


def command_start(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)
    state_dir = campaign_state_dir(args.manifest)
    command = get_command(step, args.command_index)

    for previous in step["commands"][: args.command_index]:
        if previous.get("state") not in ("completed", "failed"):
            raise CampaignError(
                f"campaign command order is blocked before index {args.command_index}"
            )

    require_running_attempt_metadata(command, step["id"], args.command_index)
    require_accepted_checkpoint(command, step["id"], args.command_index)
    if command.get("state") == "completed":
        cleanup_completed_command_artifacts(args.manifest, command)
        print("completed\t\t\t0\t")
        return

    ensure_private_directory(state_dir)
    was_running = command.get("state") in ("running", "interrupted") and bool(command.get("session"))
    restore_file = command.get("restore_file") or ""
    restore_exists = bool(restore_file) and Path(restore_file).is_file()
    if command.get("state") == "running" and was_running and not restore_exists:
        close_unknown_attempt(command, timestamp())
        was_running = False

    if not was_running:
        if command.get("restore_file"):
            Path(command["restore_file"]).unlink(missing_ok=True)
        if command.get("session"):
            Path(
                campaign_state_dir(args.manifest) / f"{command['session']}.argv"
            ).unlink(missing_ok=True)
        command["attempts"] = int(command.get("attempts", 0)) + 1
        command["session"] = (
            f"{manifest['campaign']['session_prefix']}-"
            f"{step['id']}-cmd-{args.command_index:03d}-attempt-"
            f"{command['attempts']:02d}"
        )
        command["restore_file"] = str(
            campaign_state_dir(args.manifest) / f"{command['session']}.restore"
        )
        command["state"] = "running"
        command["started_at"] = timestamp()
        command["finished_at"] = None
        command["exit_code"] = None
        command["duration_seconds"] = None
        ensure_current_attempt_outcome(command)
    else:
        ensure_current_attempt_outcome(command)
        command["finished_at"] = None
        command["exit_code"] = None
        command["duration_seconds"] = None

    restore_file = command.get("restore_file") or ""
    restore = int(was_running and bool(restore_file) and Path(restore_file).is_file())
    argv_file = ""
    if was_running and command.get("executed_argv"):
        argv_file = str(state_dir / f"{command['session']}.argv")
        with Path(argv_file).open("wb") as stream:
            for argument in command["executed_argv"]:
                stream.write(argument.encode() + b"\0")
        Path(argv_file).chmod(0o600)
    step["current_command"] = args.command_index
    command["state"] = "running"
    manifest["status"] = "running"
    write_manifest(args.manifest, manifest)
    print(f"running\t{command['session']}\t{restore_file}\t{restore}\t{argv_file}")


def record_command(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)
    command = get_command(step, args.command_index)
    if getattr(args, "argv_file", None):
        try:
            raw_args = Path(args.argv_file).read_bytes()
            if raw_args and not raw_args.endswith(b"\0"):
                raise CampaignError("campaign command argument record is not NUL terminated")
            argv = [value.decode("utf-8") for value in raw_args.split(b"\0")[:-1]]
        except (OSError, UnicodeDecodeError) as error:
            raise CampaignError(f"invalid campaign command arguments: {error}") from error
    else:
        try:
            argv = shlex.split(args.preview)
        except ValueError as error:
            raise CampaignError(f"invalid campaign command preview: {error}") from error
    if not argv:
        raise CampaignError("campaign command preview is empty")
    planned_argv = command.get("argv") or []
    stable_planned_argv = [
        value
        for value in planned_argv
        if value != "--restore"
        and not value.startswith("--session=")
        and not value.startswith("--restore-file-path=")
    ]
    stable_executed_argv = [
        value
        for value in argv
        if value != "--restore"
        and not value.startswith("--session=")
        and not value.startswith("--restore-file-path=")
    ]
    # Hashcat 8 and newer continue with the whole command, older versions with --restore.
    restore_argvs = (
        [
            planned_argv[0] if planned_argv else "",
            f"--session={command['session']}",
            f"--restore-file-path={command['restore_file']}",
            "--restore",
        ],
        [*(command.get("executed_argv") or []), "--restore-position"],
    )
    restoring = argv in restore_argvs and Path(command['restore_file'] or "").is_file()
    if not restoring and stable_executed_argv != stable_planned_argv:
        raise CampaignError(
            f"campaign command changed at step {args.step_id}, command {args.command_index}; "
            "create a new plan"
        )
    command["executed_preview"] = args.preview
    outcome = ensure_current_attempt_outcome(command)
    if restoring:
        command["restore_argv"] = argv
        if outcome.get("argv_sha256") is None and command.get("executed_argv"):
            outcome["argv_sha256"] = argv_fingerprint(command["executed_argv"])
    else:
        command["executed_argv"] = argv
        outcome["argv_sha256"] = argv_fingerprint(argv)
    write_manifest(args.manifest, manifest)


def preserve_command_inputs(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)
    command = get_command(step, args.command_index)
    preserved = command.setdefault("preserved_inputs", [])
    for value in args.path:
        if Path(value).is_file() and value not in preserved:
            preserved.append(value)
    write_manifest(args.manifest, manifest)


def checked_generated_inputs(manifest: dict, step: dict, paths: list[str]) -> bool:
    """Check a complete, immutable set; never regenerate after consuming it."""
    records = step.get("generated_inputs", [])
    if records:
        if {item["path"] for item in records} != set(paths):
            raise CampaignError("campaign generated input set changed; create a new plan")
        for item in records:
            digest = file_fingerprint(item["path"])
            if digest == "missing":
                raise CampaignError(f"Interrupted campaign input is missing and cannot be restored: {item['path']}")
            if digest != item["sha256"]:
                raise CampaignError(f"campaign generated input changed: {item['path']}")
        return True
    legacy = {
        value for command in step["commands"]
        for value in command.get("preserved_inputs", [])
    }
    if legacy:
        if not set(paths).issubset(legacy):
            raise CampaignError("Interrupted campaign has only some of the generated inputs")
        for path in paths:
            if not Path(path).is_file():
                raise CampaignError(f"Interrupted campaign input is missing and cannot be restored: {path}")
        return True
    if any(command.get("attempts", 0) for command in step["commands"]):
        raise CampaignError("campaign has consumed unregistered inputs; create a new plan")
    return False


def generated_inputs_state(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)
    print("reuse" if checked_generated_inputs(manifest, step, args.path) else "fresh")


def register_generated_inputs(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)
    checked_generated_inputs(manifest, step, args.path)
    records = []
    for value in args.path:
        digest = file_fingerprint(value)
        if digest == "missing":
            raise CampaignError(f"campaign generated input is missing: {value}")
        records.append({"path": value, "sha256": digest})
    step["generated_inputs"] = records
    validate_manifest_state(args.manifest, manifest)
    write_manifest(args.manifest, manifest)


def command_finish(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)
    command = get_command(step, args.command_index)
    if command.get("state") == "completed":
        cleanup_completed_command_artifacts(args.manifest, command)
        return
    command["state"] = args.state
    command["exit_code"] = args.exit_code
    command["duration_seconds"] = args.duration
    command["finished_at"] = timestamp()
    attempt_outcome = ensure_current_attempt_outcome(command)
    if args.state == "interrupted":
        command.setdefault("interruptions", []).append({
            "attempt": command.get("attempts"),
            "session": command.get("session"),
            "exit_code": args.exit_code,
            "duration_seconds": args.duration,
            "finished_at": command["finished_at"],
        })
        attempt_outcome["duration_seconds"] = attempt_interruption_duration(
            command, command["attempts"], command["session"]
        )
    else:
        attempt_outcome.update(
            {
                "finished_at": command["finished_at"],
                "detected_at": None,
                "outcome": args.state,
                "exit_code": args.exit_code,
                "duration_seconds": args.duration
                + attempt_interruption_duration(
                    command, command["attempts"], command["session"]
                ),
            }
        )
    if args.state == "completed":
        step["current_command"] = None
    write_manifest(args.manifest, manifest)
    if args.state == "completed":
        cleanup_completed_command_artifacts(args.manifest, command)


def update_step(args: argparse.Namespace) -> None:
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)

    step["state"] = args.state
    step["exit_code"] = args.exit_code
    step["duration_seconds"] = args.duration
    step["finished_at"] = timestamp()
    if args.commands_file and Path(args.commands_file).is_file():
        existing = step.setdefault("executed_commands", [])
        for command in read_commands(args.commands_file).get(step["id"], []):
            command_key = command_history_key(command)
            if not any(
                command_history_key(record) == command_key
                for record in existing
            ):
                existing.append(command)

    if args.state == "completed":
        preserved_inputs = {
            value
            for command in step.get("commands", [])
            for value in command.get("preserved_inputs", [])
        }
        preserved_inputs.update(item["path"] for item in step.get("generated_inputs", []))
        step["generated_inputs"] = []
        # Saved with the completed state, so a failed or interrupted deletion
        # leaves no plaintext file that the manifest has forgotten.
        step["pending_cleanup"] = sorted(preserved_inputs)
        for command in step.get("commands", []):
            command["preserved_inputs"] = []
        manifest["status"] = (
            "completed"
            if all(item.get("state") == "completed" for item in manifest["steps"])
            else "running"
        )
    elif args.state == "interrupted":
        manifest["status"] = "paused"
    else:
        manifest["status"] = "failed"
    write_manifest(args.manifest, manifest)
    if args.state == "completed":
        cleanup_completed_steps(args.manifest, manifest)


def path_is_preserved(args: argparse.Namespace) -> int:
    """Return 0 when the campaign needs the file. A failure must differ from NOT_PRESERVED."""
    manifest = load_manifest(args.manifest)
    step = get_step(manifest, args.index, args.step_id)
    if any(args.path == item["path"] for item in step.get("generated_inputs", [])):
        return 0
    if any(
        args.path in command.get("preserved_inputs", [])
        for command in step.get("commands", [])
    ):
        return 0
    return NOT_PRESERVED


def write_lock_status(path: Path, status: str) -> None:
    """Report the lock status in one step: the owner reads the file once it exists."""
    temporary_path = path.with_name(f"{path.name}.tmp")
    temporary_path.write_text(f"{status}\n", encoding="utf-8")
    os.replace(temporary_path, path)


def hold_campaign_lock(args: argparse.Namespace) -> int:
    """Hold an exclusive campaign lock until its shell owner releases it."""
    manifest_path = Path(args.manifest).expanduser().resolve(strict=False)
    state_dir = campaign_state_dir(str(manifest_path))
    ensure_private_directory(state_dir)
    ready_path = validate_state_path(args.ready, "lock readiness file", state_dir)
    release_path = validate_state_path(args.release, "lock release file", state_dir)
    lock_path = state_dir / "campaign.lock"
    if lock_path.is_symlink():
        raise CampaignError("campaign lock path must not be a symlink")
    flags = os.O_CREAT | os.O_RDWR
    flags |= getattr(os, "O_NOFOLLOW", 0)
    descriptor = os.open(lock_path, flags, 0o600)
    try:
        if os.fstat(descriptor).st_uid != os.geteuid():
            raise CampaignError("campaign lock file is not user-owned")
        os.fchmod(descriptor, 0o600)
        try:
            fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            write_lock_status(ready_path, "busy")
            return 1
        write_lock_status(ready_path, "acquired")
        while not release_path.exists():
            try:
                os.kill(args.owner, 0)
            except ProcessLookupError:
                break
            except PermissionError:
                pass
            time.sleep(0.1)
    finally:
        os.close(descriptor)
    return 0


def lock_is_held(manifest_path: str) -> bool:
    """Try to share the campaign lock. Its owner holds it exclusively. In doubt, it is held."""
    lock_path = campaign_state_dir(manifest_path) / "campaign.lock"
    try:
        descriptor = os.open(lock_path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    except OSError:
        return False
    try:
        fcntl.flock(descriptor, fcntl.LOCK_SH | fcntl.LOCK_NB)
    except OSError:
        return True
    finally:
        os.close(descriptor)
    return False


def running_owner(manifest_path: str) -> int | None:
    """Find the live process that reported the campaign lock and still holds it."""
    owner = reported_owner(manifest_path)
    # A crash leaves the report behind, and another program can get the same process number.
    return owner if owner is not None and lock_is_held(manifest_path) else None


def reported_owner(manifest_path: str) -> int | None:
    """Find a live process number among the reports of lock owners."""
    for path in campaign_state_dir(manifest_path).glob("lock-ready-*"):
        match = re.fullmatch(r"lock-ready-(\d+)-\d+", path.name)
        try:
            if match and path.read_text(encoding="utf-8") == "acquired\n":
                os.kill(int(match[1]), 0)
                return int(match[1])
        except PermissionError:
            return int(match[1])
        except (OSError, OverflowError):
            continue
    return None


def seconds_spent(command: dict) -> int:
    """Add up all attempts. Older manifests recorded only the last one."""
    attempts = command["attempt_outcomes"] or [command]
    return sum(attempt.get("duration_seconds") or 0 for attempt in attempts)


def print_status(args: argparse.Namespace) -> None:
    """Describe the campaign. This never changes the manifest or its state files."""
    manifest = load_manifest(args.manifest)
    steps = manifest["steps"]
    status = manifest.get("status")
    completed = sum(step.get("state") == "completed" for step in steps)
    print(
        f"Campaign: {manifest['campaign'].get('name')} | status: {status} | "
        f"steps: {completed}/{len(steps)} completed"
    )
    print(f"Created: {manifest.get('created_at')} by {manifest.get('release')}")
    print(f"Updated: {manifest.get('updated_at')}")
    print()

    owner = running_owner(args.manifest)
    checkpoint_missing = False
    id_width = max(len(step["id"]) for step in steps)
    for step in steps:
        commands = step["commands"]
        done = sum(command["state"] == "completed" for command in commands)
        spent = sum(map(seconds_spent, commands))
        print(
            f"{step['id']:<{id_width}}  {step.get('state', 'pending'):<11}  "
            f"commands: {f'{done}/{len(commands)}':<5}  "
            f"time: {spent // 3600:02d}:{spent % 3600 // 60:02d}:{spent % 60:02d}  {step['name']}"
        )
        for number, command in enumerate(commands, start=1):
            state = command["state"]
            if state in ("pending", "completed"):
                continue
            exit_code = command["exit_code"]
            details = state if exit_code is None else f"{state} (exit {exit_code})"
            if state == "running" and owner is not None:
                details = f"running since {command['started_at']}"
            elif state == "running":
                details = f"stopped without a result, started {command['started_at']}"
            if state in ("running", "interrupted"):
                if Path(command["restore_file"] or "").is_file():
                    details += ", checkpoint available"
                elif state == "running":
                    details += ", no checkpoint"
                else:
                    details += ", checkpoint missing"
                    checkpoint_missing = True
            print(f"{'':<{id_width}}  command {number}: {details}")

    print()
    path = shlex.quote(args.manifest)
    if owner is not None:
        print(f"Process {owner} is working on this campaign now.")
    elif status == "completed":
        if any(step.get("pending_cleanup") for step in steps):
            print("Generated files with plaintexts are left.")
            print(f"Delete them with: ./hash-cracker.sh --resume {path}")
        else:
            print("All steps are completed.")
    elif checkpoint_missing:
        print("This campaign cannot be resumed: the checkpoint of a paused command is")
        print("missing. Restore that file, or create a new plan.")
    else:
        if status != "planned":
            print("No process is working on this campaign.")
        advice = other_release_advice(manifest, args.release)
        if advice:
            print(advice)
        if status == "planned":
            print(f"Start it with: ./hash-cracker.sh --execute {path}")
        else:
            print(f"Continue it with: ./hash-cracker.sh --resume {path}")


def parser() -> argparse.ArgumentParser:
    command_parser = argparse.ArgumentParser(
        description="Manage hash-cracker campaign manifests."
    )
    commands = command_parser.add_subparsers(dest="command", required=True)

    status = commands.add_parser("status")
    status.add_argument("--manifest", required=True)
    status.add_argument("--release", required=True)
    status.set_defaults(handler=print_status)

    state_path = commands.add_parser("state-path")
    state_path.add_argument("--manifest", required=True)
    state_path.set_defaults(handler=print_state_path)

    export = commands.add_parser("validate-export")
    export.add_argument("--manifest", required=True)
    export.add_argument("--output", required=True)
    export.set_defaults(handler=validate_export)

    for name, handler in (("inputs-state", generated_inputs_state),
                          ("inputs-register", register_generated_inputs)):
        generated = commands.add_parser(name)
        generated.add_argument("--manifest", required=True)
        generated.add_argument("--index", type=int, required=True)
        generated.add_argument("--step-id", required=True)
        generated.add_argument("--path", action="append", required=True)
        generated.set_defaults(handler=handler)

    new_output = commands.add_parser("require-new-output")
    new_output.add_argument("--output", required=True)
    new_output.set_defaults(handler=require_new_output)

    create = commands.add_parser("create")
    create.add_argument("--output", required=True)
    create.add_argument("--workspace")
    create.add_argument("--name", required=True)
    create.add_argument("--kind", required=True)
    create.add_argument("--release", required=True)
    create.add_argument("--steps-file", required=True)
    create.add_argument("--commands-file", required=True)
    create.add_argument("--config", required=True)
    create.add_argument("--hashlist", required=True)
    create.add_argument("--potfile", required=True)
    create.add_argument("--wordlist", required=True)
    create.add_argument("--wordlist2", required=True)
    create.add_argument("--hashcat", required=True)
    create.add_argument("--hashtype", required=True)
    create.add_argument("--machine", required=True)
    create.add_argument("--kernel", required=True)
    create.add_argument("--loopback", required=True)
    create.add_argument("--hwmon", required=True)
    create.add_argument("--showcracked", required=True)
    create.add_argument("--fingerprint-segment-max")
    create.add_argument("--mask-speed", required=True)
    create.add_argument("--mask-seconds", required=True)
    create.add_argument("--hashcat-arg", action="append", default=[])
    create.add_argument("--artifact", action="append", default=[])
    create.set_defaults(handler=create_manifest)

    validate = commands.add_parser("validate")
    validate.add_argument("--manifest", required=True)
    validate.add_argument("--release", required=True)
    validate.add_argument("--config", required=True)
    validate.add_argument("--hashlist", required=True)
    validate.add_argument("--potfile", required=True)
    validate.add_argument("--wordlist", required=True)
    validate.add_argument("--wordlist2", required=True)
    validate.add_argument("--hashcat", required=True)
    validate.add_argument("--hashtype", required=True)
    validate.add_argument("--machine", required=True)
    validate.add_argument("--kernel", required=True)
    validate.add_argument("--loopback", required=True)
    validate.add_argument("--hwmon", required=True)
    validate.add_argument("--showcracked", required=True)
    validate.add_argument("--fingerprint-segment-max")
    validate.add_argument("--mask-speed", required=True)
    validate.add_argument("--mask-seconds", required=True)
    validate.add_argument("--hashcat-arg", action="append", default=[])
    validate.add_argument("--artifact", action="append", default=[])
    validate.set_defaults(handler=validate_manifest)

    workspace = commands.add_parser("workspace")
    workspace.add_argument("--manifest", required=True)
    workspace.set_defaults(handler=print_workspace)

    next_command = commands.add_parser("next")
    next_command.add_argument("--manifest", required=True)
    next_command.set_defaults(handler=next_step)

    running = commands.add_parser("mark-running")
    running.add_argument("--manifest", required=True)
    running.add_argument("--index", type=int, required=True)
    running.add_argument("--step-id", required=True)
    running.set_defaults(handler=mark_running)

    cleanup = commands.add_parser("cleanup")
    cleanup.add_argument("--manifest", required=True)
    cleanup.set_defaults(handler=retry_cleanup)

    update = commands.add_parser("update")
    update.add_argument("--manifest", required=True)
    update.add_argument("--index", type=int, required=True)
    update.add_argument("--step-id", required=True)
    update.add_argument(
        "--state", choices=("completed", "failed", "interrupted"), required=True
    )
    update.add_argument("--exit-code", type=int, required=True)
    update.add_argument("--duration", type=int, required=True)
    update.add_argument("--commands-file")
    update.set_defaults(handler=update_step)

    command_start_parser = commands.add_parser("command-start")
    command_start_parser.add_argument("--manifest", required=True)
    command_start_parser.add_argument("--index", type=int, required=True)
    command_start_parser.add_argument("--step-id", required=True)
    command_start_parser.add_argument("--command-index", type=int, required=True)
    command_start_parser.set_defaults(handler=command_start)

    command_finish_parser = commands.add_parser("command-finish")
    command_finish_parser.add_argument("--manifest", required=True)
    command_finish_parser.add_argument("--index", type=int, required=True)
    command_finish_parser.add_argument("--step-id", required=True)
    command_finish_parser.add_argument("--command-index", type=int, required=True)
    command_finish_parser.add_argument(
        "--state", choices=("completed", "failed", "interrupted"), required=True
    )
    command_finish_parser.add_argument("--exit-code", type=int, required=True)
    command_finish_parser.add_argument("--duration", type=int, required=True)
    command_finish_parser.set_defaults(handler=command_finish)

    command_record_parser = commands.add_parser("command-record")
    command_record_parser.add_argument("--manifest", required=True)
    command_record_parser.add_argument("--index", type=int, required=True)
    command_record_parser.add_argument("--step-id", required=True)
    command_record_parser.add_argument("--command-index", type=int, required=True)
    command_record_parser.add_argument("--preview", required=True)
    command_record_parser.add_argument("--argv-file")
    command_record_parser.set_defaults(handler=record_command)

    command_preserve_parser = commands.add_parser("command-preserve")
    command_preserve_parser.add_argument("--manifest", required=True)
    command_preserve_parser.add_argument("--index", type=int, required=True)
    command_preserve_parser.add_argument("--step-id", required=True)
    command_preserve_parser.add_argument("--command-index", type=int, required=True)
    command_preserve_parser.add_argument("--path", action="append", required=True)
    command_preserve_parser.set_defaults(handler=preserve_command_inputs)

    preserved_parser = commands.add_parser("path-preserved")
    preserved_parser.add_argument("--manifest", required=True)
    preserved_parser.add_argument("--index", type=int, required=True)
    preserved_parser.add_argument("--step-id", required=True)
    preserved_parser.add_argument("--path", required=True)
    preserved_parser.set_defaults(handler=path_is_preserved)

    lock_parser = commands.add_parser("lock-hold")
    lock_parser.add_argument("--manifest", required=True)
    lock_parser.add_argument("--ready", required=True)
    lock_parser.add_argument("--release", required=True)
    lock_parser.add_argument("--owner", type=int, required=True)
    lock_parser.set_defaults(handler=hold_campaign_lock)

    return command_parser


def main() -> int:
    args = parser().parse_args()
    try:
        result = args.handler(args)
    except (CampaignError, OSError, UnicodeError) as error:
        print(f"campaign: {error}", file=sys.stderr)
        return 1
    return result if isinstance(result, int) else 0


if __name__ == "__main__":
    raise SystemExit(main())
