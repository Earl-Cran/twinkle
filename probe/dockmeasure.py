# Measures the Dock in a screenshot: columns where the Dock row differs from the row just above it.
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
W, H = im.size
scale = W / float(sys.argv[2])            # pixels per point
strip = float(sys.argv[3])                # Dock strip height in points
dock_y = int(H - strip * scale / 2)       # middle of the Dock
ref_y = int(H - strip * scale - 12 * scale)
px = im.load()
cols = []
for x in range(W):
    a, b = px[x, dock_y], px[x, ref_y]
    cols.append(sum(abs(a[i] - b[i]) for i in range(3)) > 30)
# Longest run of differing columns, allowing small gaps.
best, start, gap = (0, 0, 0), None, 0
for x, c in enumerate(cols + [False]):
    if c:
        if start is None: start = x
        gap = 0
    elif start is not None:
        gap += 1
        if gap > 20 * scale:
            end = x - gap
            if end - start > best[0]: best = (end - start, start, end)
            start, gap = None, 0
print(f"screenshot {W}x{H} scale {scale}; Dock measured from {best[1]/scale:.0f} to {best[2]/scale:.0f} pt, width {best[0]/scale:.0f} pt")
