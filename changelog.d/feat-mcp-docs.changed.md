- **Default LLM model is now `qwen3.5:2b-q4_K_M`** instead of `llama3.2:1b`.
  The 2B model has better tool-calling for the Docs/web-search tools, and the
  Q4_K_M quantization keeps the weights (~1.3 GiB) in the same memory
  footprint as the old 1B Q8 model (~1.3 GiB); the vision projector adds
  ~0.7 GiB. Updated the repo default, devbox, dev/devhome/prod infra configs,
  and the LLM e2e expectation.
- **The Ollama S3 model cache is now partitioned per model** under
  `<s3_prefix>/<name>/<tag>/`, so switching models never restores another
  model's weights. The first deploy after this change re-pulls and re-seeds the
  configured model, and objects under the old flat `<s3_prefix>/` remain in the
  bucket until removed by hand (see `docs/plans/llm/s3-model-cache.md`).
