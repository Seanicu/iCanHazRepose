"""Optional dmgbuild layout. Run from the repository root via build.sh."""
import os

files = [os.path.abspath("dist/XiMu.app")]
symlinks = {"Applications": "/Applications"}
icon = os.path.abspath("res/main.icns")
background = os.path.abspath("res/dmg/bg.png")
icon_locations = {"XiMu.app": (192, 350), "Applications": (448, 350)}
window_rect = ((200, 120), (640, 480))
icon_size = 128
show_toolbar = False
show_status_bar = False
format = "UDZO"
