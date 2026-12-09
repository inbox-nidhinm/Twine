# CZstd

The official Zstandard decoder (decompression only), from Meta's `facebook/zstd`, release v1.5.7 (commit f8745da6ff1ad1e7bab384bd1f9d742439278e99). Twine needs it because Figma compresses the layers it puts on the clipboard with Zstandard, which macOS's own Compression framework cannot read.

Nothing here is ours, and nothing is edited:

- `zstddeclib.c` is zstd's single-file decoder, made in a checkout of that release with `python3 combine.py -r ../../lib -x legacy/zstd_legacy.h -o zstddeclib.c zstddeclib-in.c` in `build/single_file_libs`.
- `include/zstd.h` and `include/zstd_errors.h` are `lib/zstd.h` and `lib/zstd_errors.h` from the same release.
- `LICENSE` is zstd's BSD license, the one of its two (BSD or GPLv2) that Twine takes.

To update it, do the same with a newer release and change the version above.
