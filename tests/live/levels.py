# levels.py <heard.raw> <seconds>   loudness of the last seconds at each ear, and how dull the sound is (0 dB = noise-bright, less = duller)
import sys, array, math
with open(sys.argv[1], "rb") as f:
    f.seek(0, 2); n = f.tell() // 8; k = min(n, int(float(sys.argv[2]) * 48000)); f.seek((n - k) * 8); a = array.array("f", f.read(k * 8))
l, r = a[0::2], a[1::2]
power = lambda v: sum(x * x for x in v) / max(1, len(v))
db = lambda p: 10 * math.log10(p + 1e-18)
m = [x + y for x, y in zip(l, r)]
print("left %.1f right %.1f dB, highs %.1f dB, %.0f%% silence" % (db(power(l)), db(power(r)), db(power([y - x for x, y in zip(m, m[1:])])) - db(power(m)), 100 * sum(1 for x in m if x == 0) / max(1, len(m))))
