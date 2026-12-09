"""Best-effort Python-start records for the existing xp65 telemetry ingester."""


def record_start():
    # Keep all failures inside this boundary: telemetry must not break Python.
    try:
        import os

        if os.environ.get("ACCESS_PIXI_USAGE_DISABLED", "").lower() in {"1", "true", "yes"}:
            return

        import fcntl
        import json
        import pwd
        import sys
        from datetime import datetime, timezone
        from pathlib import Path

        config = json.loads(Path(__file__).with_suffix(".json").read_text())
        now = datetime.now(timezone.utc)
        user = pwd.getpwuid(os.getuid()).pw_name
        root = Path(os.environ.get("ACCESS_PIXI_USAGE_ROOT", "/g/data/xp65/.logs"))
        environment_dir = root / config["environment"]
        # Maintainers provision the environment directories with the right ACLs.
        # Never create them implicitly with the first user's umask.
        if not environment_dir.is_dir():
            return

        markers = Path(sys.prefix) / ".access-pixi-usage"
        markers.mkdir(mode=0o700, exist_ok=True)
        # One write per environment installation per UTC day. Concurrent Python
        # workers do not wait for each other; ingestion deduplicates across jobs.
        with (markers / now.date().isoformat()).open("a+") as marker:
            fcntl.flock(marker, fcntl.LOCK_EX | fcntl.LOCK_NB)
            if os.fstat(marker.fileno()).st_size:
                return

            user_dir = environment_dir / user
            user_dir.mkdir(mode=0o770, exist_ok=True)
            if user_dir.is_symlink() or user_dir.stat().st_uid != os.getuid():
                return
            record = {
                "timestamp": now.isoformat(),
                "user": user,
                "release": config["release"],
            }
            fd = os.open(user_dir / "imports.jsonl",
                         os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW, 0o660)
            with os.fdopen(fd, "a") as log:
                fcntl.flock(log, fcntl.LOCK_EX | fcntl.LOCK_NB)
                log.write(json.dumps(record, sort_keys=True) + "\n")
            # Only mark success after the persistent write, allowing retries
            # on subsequent Python starts if the log directory was unavailable.
            marker.write("1\n")
    except Exception:
        pass
