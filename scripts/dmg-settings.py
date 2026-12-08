from pathlib import Path

app = Path(defines["app"]).resolve()
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/AppIcon.icns")
background = "builtin-arrow"
window_rect = ((120, 120), (640, 280))
icon_locations = {app.name: (140, 120), "Applications": (500, 120)}
icon_size = 96
show_toolbar = False
show_status_bar = False
show_sidebar = False
