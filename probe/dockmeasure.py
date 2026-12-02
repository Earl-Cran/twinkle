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

# The Dock's top edge: in a few columns inside the Dock, the highest row that differs from far above.
left, right = best[1], best[2]
tops = []
for x in [left + int(6 * scale), left + (right - left) // 3, (left + right) // 2, right - int(6 * scale)]:
    ref = px[x, ref_y]
    top = None
    for y in range(H - 1, ref_y, -1):
        c = px[x, y]
        if sum(abs(c[i] - ref[i]) for i in range(3)) > 30:
            top = y
    if top is not None:
        tops.append((H - top) / scale)
print("Dock top edge, points up from the bottom, at four columns:", [round(t) for t in tops])
