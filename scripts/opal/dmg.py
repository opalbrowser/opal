# The disk image Opal ships in, laid out for dmgbuild
# (https://github.com/dmgbuild/dmgbuild), which writes Finder's layout file
# itself: no Finder to script and no window opening mid-build. From Cra's
# resources/dmg/settings.py (MIT, THIRD_PARTY_NOTICES.md).
#
# Opal on the left, a shortcut to Applications on the right, and between
# them what scripts/opal/dmg-background.html draws: drag one onto the other.
# The icons' places and the window's size are the ones that page draws
# around; change one, change both. scripts/opal/release.sh passes the paths
# in with -D:
#   dmgbuild -s scripts/opal/dmg.py -D app=build/Opal.app \
#     -D background=build/dmg/background.tiff Opal build/release/Opal-<version>.dmg

import os.path

app = defines["app"]  # noqa: F821 (dmgbuild's)
name = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = [name]
# The mounted volume wears the app's own icon.
icon = os.path.join(app, "Contents", "Resources", "opal.icns")
background = defines["background"]  # noqa: F821

# 640 x 400 of window under a title bar of about 32, as the installer before it had it.
window_rect = ((200, 140), (640, 432))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
sidebar_width = 0
show_icon_preview = False
show_item_info = False

arrange_by = None
icon_size = 128
text_size = 13
label_pos = "bottom"
icon_locations = {
    name: (170, 190),
    "Applications": (470, 190),
}
