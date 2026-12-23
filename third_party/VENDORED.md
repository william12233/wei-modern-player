# Vendored packages

`media_kit_hdr` and `media_kit_hdr_libs_windows` are vendored
(forked) here from pub.dev version 0.1.0, upstream:
https://github.com/getmydia/media_kit_hdr (MIT License; each
package keeps its own `LICENSE` file).

Reason: the default Windows renderer (gpu-next + Vulkan) depends
on these packages, and vendoring removes the risk of a
single-maintainer pub package disappearing or changing under us.
The root `pubspec.yaml` references them by path, so the version
is locked to what is in this directory.

Local changes from upstream 0.1.0: removed `resolution: workspace`
from both `pubspec.yaml` files (not valid for path dependencies
outside the upstream workspace). No source changes.
