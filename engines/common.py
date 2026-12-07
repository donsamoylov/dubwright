"""Общее для движков студии: обмен с приложением строками JSON через stdin / stdout.

Приложение запускает движок один раз (модель грузится один раз), потом шлет задания по строке:
  {"id": "j12", "op": "tts", ...}
Движок отвечает строками: {"event": "ready"} после загрузки, на задание — {"id", "event": "progress" | "take" | "done" | "error", ...}.
Печать библиотек уходит в stderr (приложение пишет ее в журнал), протокол — только в свой поток.
"""
import json
import os
import sys
import time
import traceback

_proto = os.fdopen(os.dup(1), "w", buffering=1, encoding="utf-8")
os.dup2(2, 1)  # print() библиотек не ломает протокол
sys.stdout = sys.stderr


def emit(**kw):
    _proto.write(json.dumps(kw, ensure_ascii=False) + "\n")
    _proto.flush()


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, file=sys.stderr, flush=True)


def serve(handlers, **ready):
    """Цикл заданий. handlers: op → f(job, out), где out(**kw) шлет событие с id задания."""
    emit(event="ready", ops=sorted(handlers), **ready)
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            job = json.loads(line)
        except Exception as e:  # noqa: BLE001
            emit(event="error", msg=f"плохая строка задания: {e}")
            continue
        jid = job.get("id")
        if job.get("op") == "quit":
            break

        def out(**kw):
            emit(id=jid, **kw)
        try:
            h = handlers[job["op"]]
            t = time.time()
            h(job, out)
            out(event="done", sec=round(time.time() - t, 1))
        except Exception as e:  # noqa: BLE001
            traceback.print_exc(file=sys.stderr)
            out(event="error", msg=f"{type(e).__name__}: {e}")
