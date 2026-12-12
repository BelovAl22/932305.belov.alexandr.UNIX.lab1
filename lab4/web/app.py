import json
import os
import time
import uuid

import redis
from flask import Flask, jsonify, request

REDIS_HOST = os.environ.get("REDIS_HOST", "broker")
db = redis.Redis(host=REDIS_HOST, port=6379, decode_responses=True)
app = Flask(__name__)

QUEUE = "tasks"     
RECENT = "recent"   

PAGE = """<!doctype html>
<html lang="ru">
<head>
<meta charset="utf-8">
<title>Масштабируемый сервис</title>
<style>
  body { font-family: sans-serif; max-width: 800px; margin: 30px auto; padding: 0 12px; }
  input, button { font-size: 16px; padding: 6px 10px; margin-right: 6px; }
  table { border-collapse: collapse; width: 100%; margin-top: 20px; }
  th, td { border: 1px solid #bbb; padding: 6px 8px; text-align: left; }
  th { background: #eee; }
  .waiting { color: #999; } .processing { color: #c60; } .done { color: #080; }
</style>
</head>
<body>
<h2>Подсчёт простых чисел (задачи распределяются между работниками)</h2>
<p>Посчитать, сколько простых чисел меньше
   <input id="n" type="number" value="300000" min="10" max="3000000">
   Сколько задач отправить:
   <input id="count" type="number" value="9" min="1" max="50" style="width:70px">
   <button onclick="send()">Отправить</button></p>
<p id="stat"></p>
<table>
  <thead><tr><th>Задача</th><th>N</th><th>Статус</th><th>Результат</th>
  <th>Обработал контейнер</th><th>Время, с</th></tr></thead>
  <tbody id="rows"></tbody>
</table>
<script>
async function send() {
  await fetch('/api/tasks', {
    method: 'POST',
    headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({n: +document.getElementById('n').value,
                          count: +document.getElementById('count').value})
  });
  refresh();
}
async function refresh() {
  const r = await fetch('/api/tasks');
  const data = await r.json();
  document.getElementById('stat').textContent =
    'В очереди: ' + data.queue_length + '. Разных работников уже ответило: ' +
    new Set(data.tasks.filter(t => t.worker).map(t => t.worker)).size;
  document.getElementById('rows').innerHTML = data.tasks.map(t =>
    '<tr><td>' + t.id.slice(0, 8) + '</td><td>' + t.n + '</td>' +
    '<td class="' + t.status + '">' + t.status + '</td>' +
    '<td>' + (t.result ?? '') + '</td><td>' + (t.worker ?? '') + '</td>' +
    '<td>' + (t.seconds ?? '') + '</td></tr>').join('');
}
setInterval(refresh, 1000);
refresh();
</script>
</body>
</html>"""


@app.get("/")
def index():
    return PAGE


@app.post("/api/tasks")
def create_tasks():
    """Создать одну или несколько задач и положить их в очередь."""
    body = request.get_json(silent=True) or {}
    n = max(10, min(int(body.get("n", 300000)), 3_000_000))
    count = max(1, min(int(body.get("count", 1)), 50))
    ids = []
    for _ in range(count):
        task_id = str(uuid.uuid4())
        task = {"id": task_id, "n": n, "status": "waiting",
                "created": time.time()}
        db.set(f"task:{task_id}", json.dumps(task), ex=3600)
        db.lpush(RECENT, task_id)
        db.ltrim(RECENT, 0, 29)           # помним только последние 30
        db.lpush(QUEUE, task_id)          # в очередь для работников
        ids.append(task_id)
    return jsonify({"created": ids})


@app.get("/api/tasks")
def list_tasks():
    """Показать последние задачи и их состояние."""
    tasks = []
    for task_id in db.lrange(RECENT, 0, -1):
        raw = db.get(f"task:{task_id}")
        if raw:
            tasks.append(json.loads(raw))
    return jsonify({"queue_length": db.llen(QUEUE), "tasks": tasks})


@app.get("/health")
def health():
    return "ok"


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
