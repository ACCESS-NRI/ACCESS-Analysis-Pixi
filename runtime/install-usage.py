"""Install the usage hook into the selected JOBFS Python, without dependencies."""

import json
import shutil
import sys
import sysconfig
from pathlib import Path


def main():
    core, expected_prefix, release = sys.argv[1:]
    if core not in {"py313", "py314", "py315"}:
        raise ValueError(f"Unknown Pixi core: {core}")
    prefix = Path(expected_prefix).resolve()
    if Path(sys.prefix).resolve() != prefix:
        raise ValueError("Usage hook must be installed by the selected environment's Python")
    site = Path(sysconfig.get_path("purelib"))
    if not site.resolve().is_relative_to(prefix):
        raise ValueError("site-packages is outside the selected environment")
    source = Path(__file__).with_name("_access_pixi_usage.py")
    shutil.copyfile(source, site / source.name)
    (site / "_access_pixi_usage.json").write_text(json.dumps({
        "environment": f"are-pixi-{core}",
        "release": Path(release).name,
    }) + "\n")
    # Write the entry point last so an interrupted install cannot load a
    # partially copied module. This also leaves existing sitecustomize intact.
    (site / "access_pixi_usage.pth").write_text(
        "import _access_pixi_usage; _access_pixi_usage.record_start()\n"
    )


if __name__ == "__main__":
    main()
