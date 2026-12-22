# Voltaz-Stable-Low — Mahiro r7 Normal, no BORE, VoidZMount

Manual GitHub Actions build for Infinix X6886, Android 16 / 6.12.58.
The user's latest direction is **follow Mahiro r7, remove BORE, and replace
NoMount with VoidZMount**. POC and the other Mahiro settings stay unchanged.
This supersedes the former ACK/r21 baseline and NoMount-retaining pipeline.
No local builds/downloads, automatic device operations, or scheduled workflows.

## Reference and intentional differences

- Reference: [`usermahiro/GKI_KernelSU_SUSFS` r7](https://github.com/usermahiro/GKI_KernelSU_SUSFS/releases/tag/r7),
  build script commit `ed3110ec99d7a349f9522d396814f4660ae30688`.
  The user confirms **Normal** boots. Its exact release ZIP is inspected on CI,
  checksum-checked, and its Normal `Image` IKCONFIG is saved as `r7.config`.
- Source: `usermahiro/android_kernel_common` pinned to
  `84b147c8527197079338e8eb617343b49d91fcf9`, the immediate parent of BORE-only
  commit `999adcfeb795fcfec9ea30028a8fe2a2c60abfae`. POC and Mahiro's defconfig,
  TCP/VM defaults and other features are retained. The older `x6886-clean`
  branch is not used or modified.
- Same ACK dependency manifest `common-android16-6.12-2025-12`, KernelSU Next
  **dev** setup from workspace root, r7 linkage fix, protected
  symbol export policy handling, source-level branding, and Bazel build path.
- VoidZMount replaces NoMount: integrate `VoidZMount/src` verbatim from pin
  `dab7642911272ec64a9bfe4c5d18d3b250d5ff4c`, verify all four file hashes,
  wire `fs/voidzmount`, and require `CONFIG_VOIDZMOUNT=y`. No NoMount setup is
  run; stale standalone source/wiring is rejected and its config request removed.
  Existing NoMount attribution/protocol names inside VoidZMount are retained,
  not mistaken for a second driver or rewritten as a cosmetic rename.
- **No forced ThinLTO flag.** r7's legacy Make path specifies `LTO=thin`, but
  its Bazel path does not. The pipeline follows the Bazel path exactly here;
  actual LTO/Rust/CRC/CFI settings are extracted from both Images, not assumed.
- Normal only: no Bypass-Image, no module CRC/version bypass. Upstream
  AnyKernel3 `gki-2.0` installer and raw `Image` layout are retained, with only
  an X6886 device guard added. No cmdline change or local ramdisk repack.
- Branding becomes `6.12.58-android16-Voltaz-Stable-Low` before compilation;
  no post-link rename, WiFi-table patch, mitigation patch, or VM tweak. Those
  older helper files remain for history but are not called by this build.

The exact source revision and moving dependencies used by the original r7
binary are not fully recorded upstream. Therefore this is an evidence-based
alignment, **not a claim of identical binaries or guaranteed boot**. KSU,
VoidZMount, AnyKernel3 and Kleaf SHAs plus the resolved manifest are saved in each
artifact. The source pin intentionally removes BORE; it does not claim that r7
itself was built from today's upstream HEAD.

## Validation and outputs

Run Actions → `build-gki` → `Action` for artifact only. Optional separate
`Pre-Release`/`Release` jobs publish after a successful build. No other inputs
silently override the r7 configuration.

1. Offline regression tests and runner preflight.
2. Sync manifest, checkout pinned Mahiro parent, verify BORE absent / POC present.
3. Download exact 38,837,346-byte r7 ZIP **on the runner only** and verify
   SHA-256 `c7967bfb4c25e9781fff9c4e9834ff42e6f635610cbb919d715bccee7988d94e`.
4. Match r7 setup/build; extract built IKCONFIG. ABI-critical differences in
    LTO, Rust/binder/ashmem, CRC, CFI, page size and core features fail packaging.
    The intentional NoMount→VoidZMount delta is separately recorded: NoMount
    must be off/absent and VoidZMount must be built-in, not a module.
   All other config deltas remain visible in `compatibility.json` for review.
5. Package Normal-only ZIP; CRC test and byte-for-byte Image check. Save
   `.config` files, provenance, source adaptation diff, logs, and checksums.

Only r7's defconfig consistency check is disabled, as in its reference script;
the kernel KMI list is not weakened. ABI/config comparison is now against the
actual r7 Normal artifact, not an unrelated LTO-none r21 baseline.

Offline tests: `python3 -B tests/test_mahiro_r7.py` (fixtures, no build).
Previous source/config tests describe the historical pipeline, not this entrypoint.

## Device status and rollback

r26 and r37 failed boot; r21 LTO-none is the last independently verified
rollback. The user also confirms Nyanmaru r7 Normal boots; no claim about the
current live kernel is made without a fresh read-only check.

New artifacts are **not device-validated**. No flash/reboot is performed by
this workflow. Preserve the proven recovery and boot backups, including
`/home/ditz/X6886_16/backup-live-20261220-ci-success/`, and the known-good r21 ZIP.
Do not lock the bootloader, wipe data, or change vbmeta.
