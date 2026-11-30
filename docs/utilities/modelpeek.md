# ModelPeek

**Question:** Which local LLMs are loaded, and how much memory and GPU are they using?

## What it shows
One card per runner that is running, with the models it has loaded and what its processes use:

| Runner | Recognised by | Loaded models from |
|---|---|---|
| **Ollama** | `ollama` (`serve`, `runner`), `ollama_llama_server`, Ollama.app | `GET http://127.0.0.1:11434/api/ps`: name, size, how much is on the GPU ("100% GPU", "48% GPU / 52% CPU"), context length, quantization, when it unloads |
| **LM Studio** | processes inside `LM Studio.app`, `~/.lmstudio` engines, `lms` | `GET http://127.0.0.1:1234/api/v0/models` (models with `state: loaded`), when LM Studio's local server is on |
| **MLX** | Python running `mlx_lm` / `mlx_vlm` (`-m mlx_lm.server`…) | the `--model` argument |
| **llama.cpp** | `llama-server`, `llama-cli`, `llama-run` and the other llama.cpp tools | the `-m` / `--model` / `--hf-repo` argument |
| **llamafile** | `*.llamafile`, `llamafile` | the `-m` argument, when given |

For each runner: total memory footprint (libproc), CPU (sampled, percent of one core) and GPU share (from the GPU's
per-process time, as in GPUPeek), and its processes with their roles.

## Downloaded models: unload and delete
Below the runners, ModelPeek lists the models **Ollama** and **LM Studio** have on disk (size, parameters, quantization,
and whether each is loaded). A loaded model can be **unloaded** (frees its memory; it stays on disk), and a model that
is not loaded can be **deleted** after a confirmation. A loaded model must be unloaded first.

| Runner | Listed from | Unload | Delete |
|---|---|---|---|
| **Ollama** | `GET /api/tags` + `/api/ps` on `127.0.0.1:11434` | `POST /api/generate {"model", "keep_alive": 0}` (`/api/embed` for embedding models) | `DELETE /api/delete {"model"}`: gone for good, pull it again to get it back |
| **LM Studio** | `GET /api/v0/models` on `127.0.0.1:1234` (server on); sizes from `lms ls --json` | `POST /api/v1/models/unload {"instance_id"}`, or `lms unload <key>` on LM Studio before 0.4 | No API: the model's file (folder for MLX models) as `lms ls --json` names it is **moved to the Trash** |

Safety:
- Every action lists the runner's models again first and refuses when the model is gone, has another digest (Ollama:
  re-pulled since you looked), is not loaded (unload) or is loaded (delete).
- Names go into a JSON body or an argument list, never a shell; names starting with `-`, containing `..` or control
  characters are refused.
- LM Studio's file must resolve (symlinks followed) to at least two levels inside its models folder (`downloadsFolder`
  from `~/.lmstudio/settings.json`, else `~/.lmstudio/models` or `~/.cache/lm-studio/models`); anything else is refused.
  Only the model's own file is moved, so other quantizations in the same folder stay. A vision model's separate
  `mmproj` file is left in place.
- Without `lms` (LM Studio's command-line tool, installed with LM Studio), LM Studio models can be unloaded but not
  deleted; delete them in LM Studio's **My Models** tab.

From MacPeek Remote, the same list is `models.library` and the actions are `models.action`, which need the Mac's
**Allow actions** switch and are recorded in the activity log.

## How it works
- `ps -axo pid=,ppid=,comm=` lists executables only. Command lines are then read (`ps -ww -o pid=,args= -p …`) only for
  processes that could be runners by their executable (Ollama, LM Studio, llama.cpp tools, llamafile, and Python for MLX).
  Of a runner's command line only the model argument is kept; the rest (which can contain API keys, as
  `llama-server --api-key` does) is never stored, shown or logged.
- Ollama's and LM Studio's APIs are asked only while their processes are running, only on `127.0.0.1`, with a 2-second
  timeout and no proxy. Nothing leaves the Mac.
- Reads every *refresh interval* (at least 3 s) only while the screen is open; the downloaded models every 30 s and
  after each action.

## Fact versus inference
Model names and sizes from an API are the runner's own. A model name from a command line is what the runner was started
with (a path is shortened to its file name). Which process belongs to which runner is inferred from names and paths. A
runner with a different port (OLLAMA_HOST, a non-default LM Studio port) shows "did not answer".

## Verified against
**Not yet verified on a Mac.** Unload and delete were written from Ollama's and LM Studio's documentation;
`lms ls --json`'s field names (`modelKey`, `path`, `sizeBytes`) and LM Studio's `downloadsFolder` setting are unverified. Fixtures in `Tests/ModelPeekKitTests/Fixtures/` were written from the runners' documented
API output. `scripts/capture-fixtures.sh` captures the real runner process names and API answers.
