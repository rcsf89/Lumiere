# Optional build: Parakeet / Fluid Speech Pro on Windows

**Handoff to the build agent.** The code is prepared, but neither a reviewed dependency nor model weights are included. Run the normal build first. This profile is separate; it does not replace the normal build script or the installer's security and signing requirements.

## Reference versions

- [Sherpa-onnx v1.12.37](https://github.com/k2-fsa/sherpa-onnx/releases/tag/v1.12.37), [commit 932f9164ec942b0dc7599cc2aa11499b76cf74bd](https://github.com/k2-fsa/sherpa-onnx/commit/932f9164ec942b0dc7599cc2aa11499b76cf74bd). Do not assume the reference version is the safest: review the actual build's code and dependencies.
- The [CMake configuration for this version](https://github.com/k2-fsa/sherpa-onnx/blob/932f9164ec942b0dc7599cc2aa11499b76cf74bd/cmake/onnxruntime-win-x64-static.cmake) specifies static ONNX Runtime 1.23.2 for Windows x64. For Release with the usual MSVC dynamic CRT (/MD), it specifies `onnxruntime-win-x64-static_lib-MD-Release-1.23.2.tar.bz2`, SHA-256 `f4596146f3aea7d9c557e466eb55af1cf8bb8e9f2a291ce4c428dd93d0501e33`. This is the author's primary reference, not verification of a downloaded archive.
- Do not use shared Sherpa/ONNX archives, Python packages, automatic model downloads or DLLs from a model directory. Renaming an import library's extension is not sufficient.

## Delegated build steps (not run during this round)

1. Prepare an isolated, offline x64 Windows environment with a reviewed toolchain (Visual Studio 2022, Windows SDK/C++/WinRT, compatible Swift/MSVC, Git and CMake). Use dedicated fixed-disk directories with space-free ASCII names. Do not reuse the normal application build tree.
2. Obtain the exact Sherpa revision and corresponding dependency tree through a separate authorised route. Verify the full source SHA and every archive's SHA before extracting it into an empty, unshared directory. Review security, licences (Apache-2.0 for Sherpa, MIT for ORT and licences of transitive dependencies) and the absence of dynamic plugins. Do not use binaries from the shared-library release downloaded by the original code.
3. In the reviewed Sherpa tree, use [sherpa-static-windows.cmake](sherpa-static-windows.cmake). **All** FetchContent dependencies must already be available as local source or appropriately populated and verified. This profile does not download or prepare archives. Adapt the following configuration example to approved folders:

```powershell
# Executar só depois de aprovar as dependências completas e desligar a rede.
cmake -S C:\Reviewed\sherpa -B C:\Reviewed\sherpa-build -G "Visual Studio 17 2022" -A x64 -C C:\Lumiere\docs\windows\sherpa-static-windows.cmake -DCMAKE_INSTALL_PREFIX=C:\Reviewed\sherpa-install
cmake --build C:\Reviewed\sherpa-build --config Release --target install
```

Do not change the profile to build with shared libraries, GPU support or downloads. Check the cache and link/compile commands for the effective configuration: static, CPU, Release and /MD. The official header and binaries must be from the same revision. A CRT or symbol-set mismatch is a blocker, not a reason to ignore linker errors.

4. In an approval directory outside the project collect **only** the required items: `include/sherpa-onnx/c-api/c-api.h` and any other headers actually needed; `lib/sherpa-onnx-c-api.lib` and its entire chain of transitive static libraries (including ORT's `.lib`); and `notices/` with licence texts and attributions. Use the CMake target's link configuration as the reference inventory and also audit DEFAULTLIB directives, import objects and transitive dependencies. Do not guess the library list from these examples. The script checks the closed inventory, sizes, digests and basic COFF archive signature; it is not a full third-party code verifier.

5. Make an external copy of the [review manifest](transducer-review.template.json). The template is **deliberately invalid**. Enter the final approved Lumière commit, evidence of review, toolchain and static linkage/no plugins, authorised direct PE import names (Windows, CRT and Swift components from a reference build plus required reviewed Windows components), and the size and SHA-256 of every file in the folder. Set the two Boolean approval fields only after actual review. Independently pin the SHA-256 of this manifest. The inventory does not approve itself.

6. From a clean clone on the isolated image, invoke the new script by absolute path. Without `-Build` it performs only configuration/media checks:

```powershell
.\scripts\build-reviewed-transducer-windows.ps1 -Bundle C:\Reviewed\Speech -ReviewedManifest C:\Reviewed\review.json -ExpectedManifestSHA256 <SHA256_APROVADO> -ExpectedCommit <COMMIT_LUMIERE_APROVADO>
```

Repeat with `-Build` only after verification and authorisation. The script calls `build-windows.cmd` and passes `-Xcxx -DLUMIERE_WITH_REVIEWED_TRANSDUCER=1`, headers from the reviewed directory, each library by absolute path, and bcrypt. The application user does not choose the paths or options. Approved files are held open without write/delete sharing. The wrapper validates normal and delay-loaded imports in the x64 PE and prints the executable SHA; it does not start tests, create an installer, publish or automatically approve the build. A file produced before a verification failure stays in the isolated build folder and **must not be distributed**.

7. In a separate, authorised later step, obtain the model weights through a reviewed route and prepare the hash/size catalogue expected by the code. Start listening only after explicit opt-in, in local mode. Do not open a different provider if the model fails. Validate real European Portuguese recognition, network isolation, rejection of tampered files (all graphs and sidecars), absence of DLLs/plugins, and cancellation. See also [local restrictions](local-transducer-pt-PT.md). The reference models support Portuguese; this does not certify performance on the European variant.

## Status

Nothing was obtained, built, installed, opened or tested in this round. The complete reviewed static dependency, its integrity values and confirmation of Windows linkage are outstanding. The build agent has an explicit, reproducible procedure starting from an approved folder; do not fill in the manifest by trial and error or relax checks to make the build pass.
