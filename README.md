# ACCESS-Analysis-Pixi

ACCESS-Analysis-Pixi is a flexible Python analysis environment for JupyterLab on Gadi's Australian Research Environment (ARE) and single-node PBS batch jobs. Analysis3 used SquashFS to solve the inode problem for its large Conda environment. Here, the installed analysis environment lives on fast JOBFS, which does not count against the shared filesystem's inode quota. JOBFS is cleared when the job ends, so each job's environment is disposable and no SquashFS layer is needed.

Choose a core environment, then tailor your dependency stack with [Pixi](https://pixi.sh/), adding packages for your analysis without changing the shared base or another user's environment.

The cores cover Python **3.13, 3.14, and 3.15**, the released versions within the [SPEC 0](https://scientific-python.org/specs/spec-0000/) support window as reviewed on **9 December 2026**. Every core includes NumPy, SciPy, pandas, xarray, Matplotlib, scikit-image, scikit-learn, NetworkX, IPython, Jupyter kernel support, and Zarr.

| Core | PBS core / ARE terminal default | ACCESS-NRI Intake catalog | MOPPy |
| --- | --- | --- | --- |
| Python 3.13 (default) | `are-pixi/current` or `are-pixi/current-py313` | Included | Included |
| Python 3.14 | `are-pixi/current-py314` | Included | Unavailable upstream |
| Python 3.15 | `are-pixi/current-py315` | Unavailable upstream | Unavailable upstream |

In ARE, **any one of these modules exposes all three notebook kernels**. Choose Python 3.13, 3.14, or 3.15 from JupyterLab's kernel selector; the module suffix selects the terminal's default Python.

MOPPy currently requires Python `<3.14`. The Intake catalog requires pandas `<3`, whose published builds do not support Python 3.15. Consequently, **3.13 is the complete ACCESS core**, 3.14 includes the catalog, and 3.15 provides the scientific core only. These restrictions come from the published [MOPPy](https://pypi.org/project/access-moppy/) and [catalog](https://pypi.org/project/access-nri-intake/) dependencies; recheck them when updating the bases.

SPEC 0 defines support windows rather than a prescribed set of matching package versions. [`pixi.toml`](pixi.toml) sets reviewed version floors and solves each Python minor independently; [`pixi.lock`](pixi.lock) records exact compatible builds. The default is an alias of `py313`. The current lock uses NumPy 2.5.5, SciPy 1.18.1, Matplotlib 3.11.2, scikit-image 0.26.0, scikit-learn 1.9.1, NetworkX 3.7, and xarray 2026.12.0. pandas is 2.3.3 on 3.13/3.14 and 3.1.2 on 3.15. ACCESS packages come from the `accessnri` channel; scientific packages come from conda-forge. MOPPy's required CMIP7 data-request API is installed from PyPI and cached alongside the conda packages.

From a checkout, select a core with `pixi run -e py314 python` (or `py313`/`py315`). Packages available for Linux through these channels or PyPI can be added when your session has network access and their dependencies are compatible.

## Start an ARE session

In the ARE JupyterLab form:

1. Choose a project that can read the installed Pixi release. Include that release's `gdata` project and any projects containing your data in **Storage**.
2. Request at least **16 GB JOBFS** for the shared cache and core installations, plus space for your analysis. Leave the Python/Conda virtual environment fields and **Pre-script** empty.
3. Set **Module directories** to `/g/data/xp65/public/modules` and **Modules** to `are-pixi/current`.
4. In JupyterLab's file browser, open the folder where you want to create the notebook. Click **+** and choose **Python 3.13 (Pixi JOBFS)**, **Python 3.14 (Pixi JOBFS)**, or **Python 3.15 (Pixi JOBFS)**. Run `%pwd` in the notebook to see its starting directory.

The module prepares the terminal's default core at startup and lists all three kernels. Other cores are installed offline when their first notebook starts, so the first launch can take longer. Notebooks using different Python versions can run together. All cores share one package cache on JOBFS, with separate installed environments and package choices. Each core's `pixi.toml` and `pixi.lock` are automatically kept in `~/pixi-sessions` on persistent storage; no copying before logout is needed. Use `are-pixi/current-py314` or `are-pixi/current-py315` if you also want that version as the terminal default. Existing ARE sessions need a new allocation to receive the updated kernel menu.

If a kernel fails to start, check the ARE job log and `$PBS_JOBFS/are-pixi-py314/startup.log` (substitute your core). The catalog additionally needs `gdata/xp65` and the storage projects containing the data you want to read; installation does not grant data access.

## Run a PBS batch job

Use [`examples/analysis.pbs`](examples/analysis.pbs) as a starting point. Set your compute project, resources, and all required storage projects, including `gdata/xp65` for the release. Request at least **16 GB JOBFS**, save the script beside your `analysis.py` on persistent storage, and submit it with `qsub analysis.pbs`.

The job loads the same module used in ARE:

```bash
set -euo pipefail
module use /g/data/xp65/public/modules
module load are-pixi/current
python analysis.py
```

Replace `current` with `current-py314` or `current-py315` to select another core. In an ordinary PBS job, the module prepares the released base offline and puts its Python and command-line tools on `PATH`. No Jupyter configuration or kernel is needed. Keep `set -e` so a failed module load stops the job before your analysis runs. Startup diagnostics go to the job log and `$PBS_JOBFS/are-pixi-$PIXI_JOBFS_CORE/startup.log`. In ARE, the presence of `CONFIG_FILE` selects the existing Jupyter setup instead, preserving the server's Python.

Each new job starts from the selected shared base. Reloading the same release and core within a job reuses its environment and preserves additions; switching releases for that core requires a new job. Load one core module at a time. For reproducible runs, use a versioned module such as `are-pixi/r-<commit SHA>-py314`; `are-pixi/r-<commit SHA>` selects that release's default. Save results outside JOBFS before the job ends.

Batch jobs set `PIXI_OFFLINE=true`: ordinary Gadi compute queues cannot download missing packages ([NCI queue guidance](https://opus.nci.org.au/spaces/Help/pages/236880996/Queue%2BStructure%2Bon%2BGadi...)). Packages added in another ARE session are not included automatically. Reproducing a customised environment offline requires its manifest, lockfile, and complete package cache; this release supports the shared base and does not yet provide a custom-environment export/import workflow.

This batch setup supports **one compute node**. Multi-node MPI or distributed Dask jobs need the environment prepared separately on every node because JOBFS is node-local; loading the module on the first node does not prepare the others.

## Add packages for your analysis

Run `pixi add` in an ARE terminal:

```bash
pixi add seaborn
pixi add --pypi humanize
```

In a notebook cell, prefix the command with `!`, for example `!pixi add seaborn`. The first terminal command above adds a conda package; `--pypi` adds a PyPI package. The included `pixi` wrapper directs these commands to your session's persistent manifest and selected Python feature, then installs only that core on JOBFS. You do not need to edit this repository or create a separate project. An explicit `--manifest-path` uses ordinary Pixi behavior. For other Pixi commands, specify the saved manifest and environment explicitly, for example `pixi run --manifest-path "$PIXI_SESSION_PROJECT/pixi.toml" -e "$PIXI_JOBFS_CORE" python`. If you add or replace a package that is already imported, restart the notebook kernel before using the new version.

Notebook commands target that notebook's kernel: `!pixi add` in Python 3.14 updates only its saved project. Terminal commands target the module's default core, which is Python 3.13 for `are-pixi/current`.

Additions need network access and must be available for the platform with compatible dependencies. ARE sessions are expected to have network access for this step; ordinary PBS jobs often do not. The pinned base is installed offline, so starting an ARE session does not depend on a package download.

## Keep or share your additions

Each ARE or PBS allocation starts from the released base. Its live `pixi.toml` and `pixi.lock` are stored automatically in `~/pixi-sessions/<job-id>/<core>-<unique-id>/`, alongside `session-info.txt` recording the release, core, job and creation time. Package changes update those persistent files immediately. The installed packages and package cache stay on JOBFS and disappear when the job ends. The shared release and other sessions are unaffected.

The startup log prints **Pixi session files:** followed by the saved directory. During the session, find it with `echo "$PIXI_SESSION_PROJECT"` in a terminal or `!echo "$PIXI_SESSION_PROJECT"` in a notebook. Each session directory is private to your account, and separate jobs or cores cannot overwrite each other's files. Reloading the module or retrying a failed install reuses that job's directory. Saved sessions are not automatically deleted.

To choose another persistent location, set `PIXI_SESSION_ROOT=/g/data/<project>/<user>/pixi-sessions` in ARE's **Environment variables** field, or export it before loading the module in a PBS script. Use an absolute path on mounted, writable persistent storage and include its project in the job's **Storage** request. The default requires no configuration. If saving fails, startup stops with an error; a path inside JOBFS is rejected, including through a symlink. Changing this setting after startup does not move the current session.

Pixi's project-local `.pixi/config.toml` directs installed environments to that allocation's JOBFS. To use the saved specification in a future standalone Pixi project, copy just `pixi.toml` and `pixi.lock` into the new project; the old `.pixi` configuration and environment link refer to the finished job. New module sessions still start from the released base: automatic resume is not provided. Offline recreation additionally requires a complete package cache.

To make a package part of the shared default, propose a change to this repository's manifest and lock file through a pull request. Once that change is reviewed and deployed, new ARE sessions using `are-pixi/current` receive the updated base; running sessions keep their existing environment.

## For maintainers

Usage counts record when an NCI account starts Python in a Pixi environment,
including an ARE kernel or a batch script. Only the account, UTC timestamp and
release are logged; the environment is identified by `are-pixi-py313`,
`are-pixi-py314` or `are-pixi-py315`. Repeated starts and different releases do
not increase the unique-user count. Setup checks are excluded. Logs persist on
xp65, and a logging failure does not prevent analysis from running.
The existing XP65 Grafana dashboard has two Pixi panels: unique users overall
and per environment, for the selected time range. See
[usage tracking setup](docs/usage-tracking.md) for permissions and ingestion.

The shared cache is built on the GitHub runner from the checked-in manifest and lock file, tested offline on Gadi JOBFS, and deployed as a versioned release. The `are-pixi/current` module points to the active release; older versioned modules remain available. See the [deployment and rollback guide](docs/deployment.md) for GitHub Actions setup, Gadi requirements, release verification, and base package updates.

Run `bash scripts/check.sh` for local manifest, pin, and shell checks, and `bash tests/wrapper.sh` for session package additions. With Environment Modules installed (or `MODULES_INIT` set to its Bash initialization script), run `for core in py313 py314 py315; do bash tests/runtime.sh "$core"; done` to test batch and ARE selection, concurrent kernel startup, persistent storage, retries and cleanup using a small fake package installer. Run `PIXI_TEST_BIN=/path/to/pinned/pixi bash tests/persistence.sh` to verify actual Pixi package additions and detached environments with tiny local packages and no network access. CI runs this after downloading the pinned binary. The protected Gadi checks build all three cores, install each offline on real JOBFS, test numerical operations and Zarr/NetCDF round trips, open the Gadi catalog where included, and execute all three ARE kernels together after one module load within 16 GB JOBFS. A release is promoted only after all three pass.
