"""Sends small signed frames one at a time, after every message that's waiting.

A table that uses this has a row per frame, with `frame`, `state`, `heard` and `time`.
`heard` stays 0 until the radio may have sent one.
"""

import time

STALE = 900
FAILED = ("Stale", "Uncertain", "Refused")


class FrameQueue:
    table = ""

    def __init__(self, store):
        self.store, self.db, self.lock = store, store.db, store.lock
        self.awaiting = {}

    def _interrupted(self):
        """A send cut off by a restart may have gone out."""
        self.db.execute(f"update {self.table} set state='Uncertain' where state='Sending'")

    def _forget(self, row):
        if row:
            self.awaiting = {k: v for k, v in self.awaiting.items() if v != row["frame"]}

    def dispatch(self, send):
        """Sends one. Called only when no report, signature, follow-up or chat is waiting."""
        with self.lock, self.db:
            self.db.execute(
                f"update {self.table} set state='Stale' where state='Queued' and time<?",
                (time.time() - STALE,),
            )
            row = self.db.execute(
                f"select * from {self.table} where state='Queued' order by time,rowid limit 1"
            ).fetchone()
            if not row:
                return False
            self.db.execute(
                f"update {self.table} set state='Sending' where frame=?", (row["frame"],)
            )
        state, pending = "Uncertain", None
        try:
            result = send(row["frame"])
            if isinstance(result, tuple):
                state, pending = result
            elif result in ("Handed to radio", "Simulated", "Refused"):
                state = result
        finally:
            with self.lock, self.db:
                self._finish(row["frame"], state)
                if pending:
                    self.awaiting[pending] = row["frame"]
        return True

    def _finish(self, frame, state):
        self.db.execute(
            f"update {self.table} set state=?,heard=case when ?='Refused' then heard else ? end where frame=?",
            (state, state, time.time(), frame),
        )

    def settle(self, pid, result):
        with self.lock, self.db:
            frame = self.awaiting.pop(pid, None)
            if frame:
                self._finish(frame, "Refused" if result else "Handed to radio")

    def end_session(self):
        with self.lock:
            self.awaiting.clear()
