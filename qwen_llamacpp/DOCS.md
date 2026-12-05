# Qwen3.5 Local Chat (llama.cpp)

Runs the **Qwen3.5-2B** language model entirely on your own Home Assistant
machine, using [llama.cpp](https://github.com/ggml-org/llama.cpp). No account,
no cloud: your chats never leave your network. The only download is the model
file itself, once, from Hugging Face.

You get

- a **web chat page** (the *Open Web UI* button on the app page), and
- an **OpenAI-compatible API** at `http://<app-hostname>:8080/v1` for other
  software. The hostname is on the *Info* tab of the app.

## First start

1. Optional: open the *Configuration* tab. The defaults are fine to begin with.
2. Press **Start** and watch the **Log** tab.
3. On the first start the app downloads the model (about 2 GB for the default
   file) into its own storage and then loads it. The log shows progress. The
   model stays stored, so later starts skip the download.
4. When the log says the server is listening, press **Open Web UI** and chat.

The app does not start with Home Assistant by default, because the model needs
RAM. Switch *Start on boot* on in the app page if you want it always available.

## Options

| Option | Default | What it does |
| --- | --- | --- |
| `model_repo` | `unsloth/Qwen3.5-2B-GGUF` | Hugging Face repository (`owner/name`) with the GGUF file. |
| `model_file` | `Qwen3.5-2B-Q8_0.gguf` | The file to use. Q8_0 (2.0 GB) is closest to the original quality. `Qwen3.5-2B-Q4_K_M.gguf` (1.3 GB) needs less RAM, with some loss of quality. |
| `thinking` | off | Let the model think before it answers (see below). |
| `reasoning_budget` | 1024 | Most tokens it may spend thinking. `0` = no limit. |
| `context_size` | 8192 | Tokens of chat history and thinking the model can keep. More uses more RAM. |
| `threads` | 2 | CPU threads. Use `1` to leave a core for Home Assistant. |
| `prompt_cache_mb` | 512 | RAM for caching earlier prompts. `0` turns it off. |
| `idle_sleep_seconds` | 900 | Unload the model from RAM after this much idle time. It reloads on the next request. `0` keeps it loaded. |
| `temperature` | empty | Optional override. Empty = recommended value. |
| `top_p` | empty | Optional override. Empty = recommended value. |
| `api_key` | empty | Optional. If set, API clients must send it as a Bearer token. |
| `extra_args` | empty | Advanced: extra `llama-server` arguments separated by spaces (no quoting). |

The sampling values follow the recommendations of the Qwen team: temperature
0.7 and top-p 0.8 for normal answers, temperature 1.0 and top-p 0.95 in
thinking mode, with top-k 20, min-p 0 and presence penalty 1.5 in both. They
are the server defaults; a client that sends its own values overrides them.

To use another model from Hugging Face, change `model_repo` and `model_file`
together. Only single-file GGUF models are supported. If the file name is wrong
the log lists the files the repository has. A model you switch away from stays
stored in the app's data until you uninstall the app.

## Thinking mode

Qwen3.5-2B answers directly by default. With `thinking` on it first writes out
its reasoning, which can give smarter answers on hard questions, but:

- it generates many more tokens before the answer, so it is **much slower**,
- a 2B model can **loop** while thinking. `reasoning_budget` is the safety net
  that forces it to answer after that many tokens. Reports exist that the limit
  is not applied on some llama.cpp builds. If a reply never ends, press stop in
  the chat page.
- keep `context_size` at 8192 or more.

## Speed and memory

These are rough expectations for a dual-core 1.35 GHz AMD E1-6010 class CPU
without a GPU, **not measured numbers**:

- The default Q8_0 file needs roughly 2.5 GB of RAM while loaded.
- Expect very roughly 0.5 to 1 token per second. A short answer takes minutes.
  With thinking on, a single answer can take tens of minutes.
- The first message after an idle unload also has to load the model again.

If answers are too slow or memory is tight, try `Qwen3.5-2B-Q4_K_M.gguf`, a
smaller `context_size`, and keep `idle_sleep_seconds` set so the RAM is freed
when you are not chatting. If Home Assistant feels sluggish while the model is
answering, set `threads` to `1`.

The first lines of the log show your CPU and which SIMD instruction sets it has.
llama.cpp then loads the fastest CPU backend your processor supports; its own
log lines say which one.

## Using the API from other software

```bash
curl http://<app-hostname>:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"model":"qwen3.5-2b","messages":[{"role":"user","content":"Hello"}]}'
```

Other apps on the same Home Assistant host reach it at
`http://<app-hostname>:8080/v1`. To keep it off your LAN, clear the host port in
the *Network* section of the app; the hostname route keeps working.

Home Assistant can use such a server through community integrations, for
example [Local OpenAI LLM](https://github.com/skye-harris/hass_local_openai_llm).
Be aware that Home Assistant's voice and assistant prompts are long, and
prompts are slow to process on this kind of CPU.

## Updating llama.cpp

The app is built on the official `ghcr.io/ggml-org/llama.cpp:server` image. That
is a rolling tag. To pin a specific llama.cpp build, change the `FROM` line in
the `Dockerfile` to a build tag such as `server-b1234`. Tags are listed on the
[llama.cpp package page](https://github.com/ggml-org/llama.cpp/pkgs/container/llama.cpp).
After changing the `Dockerfile`, raise `version` in `config.yaml`, commit, reload
the app store in Home Assistant and update the app so it is rebuilt.

## Troubleshooting

- **"The file ... does not exist in ..."**: the log prints the available
  files; copy one into `model_file`.
- **Download stopped**: just start the app again, it resumes.
- **App gets killed or the machine runs out of memory**: use the Q4_K_M file,
  lower `context_size`, and stop other heavy apps.
- **Nothing happens after the web page opens**: the model may still be loading
  or reloading after an idle unload. Check the log.
