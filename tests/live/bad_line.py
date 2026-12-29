# bad_line.py <listen port> <to port> <delay ms> <jitter ms> <loss %>   a bad network between two copies: every packet both ways late,
# unevenly late, sometimes lost. Overtaking happens. Unlike dev.txt's lag= it also deceives ENet's own measuring.
import heapq, random, select, socket, sys, time
port, to, delay, jitter, loss = int(sys.argv[1]), int(sys.argv[2]), *map(float, sys.argv[3:6])
front = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); front.bind(("127.0.0.1", port))
backs, line, n = {}, [], 0                     # one socket towards the host for each player
while True:
    wait = max(0, line[0][0] - time.time()) if line else 1
    for s in select.select([front, *backs.values()], [], [], wait)[0]:
        try: data, who = s.recvfrom(65536)
        except OSError: continue
        if s is front:
            if who not in backs: backs[who] = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); backs[who].bind(("127.0.0.1", 0))
            out = (backs[who], ("127.0.0.1", to))
        else: out = (front, next(k for k, v in backs.items() if v is s))
        if random.random() * 100 < loss: continue
        n += 1; heapq.heappush(line, (time.time() + (delay + random.random() ** 3 * jitter * 2) / 1000, n, data, out))
    while line and line[0][0] <= time.time():
        _, _, data, (s, a) = heapq.heappop(line)
        try: s.sendto(data, a)
        except OSError: pass
