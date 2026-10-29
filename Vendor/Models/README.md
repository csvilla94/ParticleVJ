# Models

Not in git. `Tools/fetch-depth-model.sh` downloads them here; the build compiles them into the app.

- **DepthAnythingV2SmallF16.mlpackage**: Depth Anything V2 Small (Lihe Yang et al., 2024), Core ML F16 conversion by Apple, from `apple/coreml-depth-anything-v2-small` on Hugging Face, revision `cfef6f6f2a70783dedc0bfae40cecbc2052285d3`. 49.8 MB, 24.8M parameters. Apache License 2.0 (https://www.apache.org/licenses/LICENSE-2.0); credited in the app's About window (`Sources/App/Credits.rtf`). Input: 518×392 BGRA image `image`. Output: 518×392 Float16 `depth`, relative inverse depth (larger = nearer).
