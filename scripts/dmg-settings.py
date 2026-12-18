# dmgbuild settings for Servera.dmg (docs/mac.md), read by scripts/mac-release.sh:
#   dmgbuild -s scripts/dmg-settings.py -D app=<Servera.app> -D background=<tiff> Servera <out.dmg>
# The window shows the app on the left and Applications on the right, over a background with an
# arrow between them (tools/mac/make-dmg-background.swift draws it at the same places).
import os.path

app = defines["app"]  # noqa: F821 (dmgbuild passes `defines`)
background = defines["background"]  # noqa: F821

format = "UDZO"
compression_level = 9
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = [os.path.basename(app)]

# The window: 600 x 380 points of content, no toolbar, sidebar or status bar.
window_rect = ((200, 160), (600, 380))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 112
text_size = 13
arrange_by = None
icon_locations = {
    os.path.basename(app): (165, 160),
    "Applications": (435, 160),
}
