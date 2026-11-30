# dmgbuild settings for Devtop's disk image. Used by scripts/package.sh:
#   dmgbuild -s scripts/dmg-settings.py -D app=dist/Devtop.app "Devtop 0.5.4" dist/Devtop-0.5.4.dmg
# The background is drawn by scripts/make-dmg-background.swift (660×420 points, icons at the arrow's ends).
import os.path

app = defines.get("app", "dist/Devtop.app")  # noqa: F821 (defines is provided by dmgbuild)
name = os.path.basename(app)

format = "UDZO"
compression_level = 9
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "App.icns")  # the mounted volume's icon

# dmgbuild picks up dmg-background@2x.png next to it for Retina screens.
background = "Resources/dmg-background.png"
window_rect = ((200, 120), (660, 420))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
include_icon_view_settings = True
arrange_by = None
icon_size = 96
text_size = 13
label_pos = "bottom"
icon_locations = {name: (170, 205), "Applications": (490, 205)}
