# Licensing and provenance

Copyright © 2026 Federico Calicchia. The original installer, native manager, shared preferences, helper tools,
tests and documentation are available under the [MIT License](LICENSE).

The patch assembled from `compositor/` modifies [System76's COSMIC compositor](https://github.com/pop-os/cosmic-comp/tree/0681eaf68324d2afd8cac175d1e10a22b7d34cdf).
Upstream authors retain their rights. The patch and the Arch recipe in
`packaging/arch/` use [GPL-3.0-only](LICENSES/GPL-3.0-only.txt). The resulting
modified compositor is distributed under GPL-3.0-only. The modular source
archive contains both sets of files and preserves their respective terms.
The GPL text in the extracted archive is named `LICENSES/GPL-3.0-only.txt`. The catalog records the upstream commit for each later build.

Federico Calicchia modified the compositor on 16 December 2026 to implement
interactive three-finger gestures, overview and app-library transitions,
adaptive workspace switching, dock rendering and motion tests. The development branch adds live preferences on 21 December 2026. Apply the
patch to commit `0681eaf68324d2afd8cac175d1e10a22b7d34cdf` of `pop-os/cosmic-comp`.

COSMIC Gestures is an independent project. The names, desktop artwork and
application icons shown in screenshots belong to their respective owners.

The [libdisplay-info 0.4 compatibility patch](compatibility/arch/libdisplay-info-0.4.patch)
by Reilly Brogan is preserved from the [Arch Linux cosmic-comp package](https://gitlab.archlinux.org/archlinux/packaging/packages/cosmic-comp/-/tree/main)
for COSMIC 1.12.0. Its embedded attribution and the compositor's GPL-3.0-only terms apply.
