
import json
import os
import socket
import time

import redis

REDIS_HOST = os.environ.get("REDIS_HOST", "broker")
QUEUE = "tasks"
ME = socket.gethostname()  


def connect():
    while True:
        try:
            db = redis.Redis(host=REDIS_HOST, port=6379, decode_responses=True)
            db.ping()
            return db
        except redis.exceptions.ConnectionError:
            print("Брокер ещё не готов, жду...", flush=True)
            time.sleep(1)


def count_primes(n):
    count = 0
    for x in range(2, n):
        is_prime = True
        d = 2
        while d * d <= x:
            if x % d == 0:
                is_prime = False
                break
            d += 1
        if is_prime:
            count += 1
    return count


def main():
    db = connect()
    print(f"Работник {ME} запущен", flush=True)
    while True:
        item = db.brpop(QUEUE, timeout=5)
        if item is None:
            continue
        task_id = item[1]
        raw = db.get(f"task:{task_id}")
        if raw is None:
            continue
        task = json.loads(raw)

        task["status"] = "processing"
        task["worker"] = ME
        db.set(f"task:{task_id}", json.dumps(task), ex=3600)
        print(f"{ME}: взял задачу {task_id[:8]} (n={task['n']})", flush=True)

        started = time.time()
        task["result"] = count_primes(task["n"])
        task["seconds"] = round(time.time() - started, 2)
        task["status"] = "done"
        db.set(f"task:{task_id}", json.dumps(task), ex=3600)
        print(f"{ME}: готово {task_id[:8]} -> {task['result']}", flush=True)


if __name__ == "__main__":
    main()
