# Local AI apps for Home Assistant (llama.cpp)

A Home Assistant app repository (apps were called add-ons before) with one app:

| App | What it does |
| --- | --- |
| **Qwen3.5 Local Chat (llama.cpp)** | Runs the Qwen3.5-2B model locally with llama.cpp. Web chat page and OpenAI-compatible API. No cloud. |

## Install

1. Put this repository on GitHub and make it **public**, because Home Assistant
   cannot read a private one. `repository.yaml` and the `qwen_llamacpp` folder
   must be at the top level of the repository, not inside another folder.
2. In Home Assistant open **Settings > Apps > Install app**, then the **three
   dots menu** (top right) > **Repositories**.
   (Older versions: Settings > Add-ons > Add-on store > three dots > Repositories.)
3. Paste the repository URL, for example `https://github.com/<you>/<repo>`, press
   **Add**, then **Close**, and reload the page.
4. Open **Qwen3.5 Local Chat (llama.cpp)** and press **Install**. Home Assistant
   builds it locally, which takes a few minutes.
5. Press **Start** and watch the **Log** tab. The first start downloads the
   model (about 2 GB) once. When the log says the server is listening, press
   **Open Web UI**.

Options, speed and memory notes, thinking mode and the API are described in
[qwen_llamacpp/DOCS.md](qwen_llamacpp/DOCS.md).

## Layout

```
repository.yaml          repository name, read by Home Assistant
qwen_llamacpp/
  config.yaml            app definition and options
  Dockerfile             official llama.cpp server image plus jq
  run.sh                 reads options, downloads the model, starts llama-server
  translations/en.yaml   option labels shown in the UI
  DOCS.md  README.md  CHANGELOG.md
```
