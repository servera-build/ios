# The whole App Store set from a folder of simulator captures, composed at once.
# Usage: screenshots.py <captures>, which holds p1.png … p6.png (iPhone), t1.png … t6.png (iPad)
# and d1.png … d6.png (iPhone Duo), one per picture in the order below.
import subprocess
import sys
from pathlib import Path

here = Path(__file__).parent
shots = here.parent.parent / "docs/app-store/screenshots"
captures = Path(sys.argv[1])

pictures = [
    ("01-your-servers", "Your servers,", "in your pocket."),
    ("02-know-the-moment", "Know the moment", "it breaks."),
    ("03-lock-screen", "Every deploy,", "on your Lock Screen."),
    ("04-fix-it", "Something wrong?", "Fix it from anywhere."),
    ("05-logs", "Logs,", "as they happen."),
    ("06-status", "Status", "at a glance."),
]
# Folder, width, height and the corner of the screen in the capture's own pixels.
devices = {"p": ("iphone-6.3", 1206, 2622, 150), "t": ("ipad-13", 2752, 2064, 64), "d": ("iphone-duo", 2853, 2007, 150)}

running = []
for key, (folder, width, height, corner) in devices.items():
    for number, (name, lead, point) in enumerate(pictures, 1):
        if key == "t" and number == 1:
            point = "wherever you are."  # an iPad is no pocket's size
        capture, out = str(captures / f"{key}{number}.png"), str(shots / folder / f"{name}.png")
        if key == "p":
            command = [here / "compose.py", capture, out, lead, point]
        else:
            command = [here / "compose_any.py", capture, out, str(width), str(height), lead, point, str(corner)]
        running.append(subprocess.Popen([sys.executable, *map(str, command)]))
sys.exit(max(job.wait() for job in running))
