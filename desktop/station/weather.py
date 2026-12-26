"""EXPERIMENTAL. Hears NOAA Weather Radio alerts and passes them to the mesh.

See docs/message-format/weather-alerts.md. A USB receiver feeds rtl_fm, and multimon-ng
decodes the digital header (SAME) at the start of each alert. Neither needs internet.
"""

import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from collections import deque
from datetime import datetime, timedelta, timezone
from typing import NamedTuple

from fastapi import HTTPException
from pydantic import BaseModel

from .protocol import ROOT
from .weather_online import Online

try:
    from zoneinfo import ZoneInfo

    # Iowa's time, whatever the computer is set to. A Raspberry Pi often runs on UTC.
    LOCAL = ZoneInfo("America/Chicago")
except Exception:
    LOCAL = None

COUNTIES = json.loads((ROOT / "data/counties.json").read_text(encoding="utf-8"))
CHANNELS = ("162.400", "162.425", "162.450", "162.475", "162.500", "162.525", "162.550")
EVENTS = dict(
    TOR="Tornado Warning",
    SVR="Severe Thunderstorm Warning",
    FFW="Flash Flood Warning",
    EWW="Extreme Wind Warning",
    SQW="Snow Squall Warning",
    TOA="Tornado Watch",
    SVA="Severe Thunderstorm Watch",
    FFA="Flash Flood Watch",
    FLW="Flood Warning",
    FLA="Flood Watch",
    BZW="Blizzard Warning",
    WSW="Winter Storm Warning",
    WSA="Winter Storm Watch",
    HWW="High Wind Warning",
    HWA="High Wind Watch",
    DSW="Dust Storm Warning",
    SVS="Severe Weather Statement",
    FFS="Flash Flood Statement",
    FLS="Flood Statement",
    SPS="Special Weather Statement",
    CDW="Civil Danger Warning",
    CEM="Civil Emergency Message",
    EVI="Evacuation Immediate",
    SPW="Shelter in Place Warning",
    HMW="Hazardous Materials Warning",
    NUW="Nuclear Power Plant Warning",
    RHW="Radiological Hazard Warning",
    FRW="Fire Warning",
    LEW="Law Enforcement Warning",
    LAE="Local Area Emergency",
    TOE="911 Telephone Outage",
    CAE="Child Abduction Emergency",
    EAN="National Emergency Message",
    RWT="Required Weekly Test",
    RMT="Required Monthly Test",
    NPT="National Periodic Test",
    DMO="Practice or Demo",
)
TESTS = {"RWT", "RMT", "NPT", "DMO"}
# Life-threatening and soon. The owner can change the list.
SENT_AT_FIRST = ["TOR", "SVR", "FFW", "EWW", "SQW", "EVI", "SPW", "CDW", "TOE"]
HEADER = re.compile(
    r"ZCZC-(WXR|EAS|CIV|PEP)-([A-Z]{3})((?:-\d{6}){1,31})\+(\d{2})([0-5]\d)-(\d{3})(\d{2})(\d{2})-([^-\x00-\x1f]{1,8})-"
)
TRAILER = re.compile(
    r" \[SAME ([A-Z]{3}) (\d{3})(\d{2})(\d{2})\+(\d{2})([0-5]\d) (\S{1,8})((?: \d{6}){1,31})\]$"
)
BYTES = 165
EVERYWHERE = {"000000", "019000"}
CLOCK = "This computer's clock looks wrong. Alerts still go out, but check the time."
# The stations test every Wednesday. Longer than this without hearing anything is a problem.
QUIET_DAYS = 9
GONE = "No sound from the receiver. Check that it's plugged in."
STOPPED = "The decoder stopped. Trying again."


class Alert(NamedTuple):
    event: str
    start: float
    minutes: int
    issuer: str
    counties: tuple
    # How many more counties the message had no room to name.
    more: int = 0

    @property
    def end(self):
        return self.start + self.minutes * 60

    @property
    def key(self):
        """The same alert, whichever counties were passed along."""
        return f"{self.event}/{int(self.start)}/{self.minutes}/{self.issuer}"

    @property
    def title(self):
        return EVENTS.get(self.event, f"Weather alert ({self.event})")


def when(day, hour, minute, near):
    """The header has no year. Take the one closest to `near`."""
    year = datetime.fromtimestamp(near, timezone.utc).year
    found = []
    for y in (year - 1, year, year + 1):
        at = datetime(y, 1, 1, tzinfo=timezone.utc) + timedelta(
            days=day - 1, hours=hour, minutes=minute
        )
        if at.year == y:
            found.append(at.timestamp())
    return min(found, key=lambda t: abs(t - near)) if found else None


def build(event, day, hour, minute, hours, minutes, issuer, counties, now):
    if not 1 <= day <= 366 or hour > 23 or minute > 59:
        return None
    start, length = when(day, hour, minute, now), hours * 60 + minutes
    if start is None or not length:
        return None
    return Alert(event, start, length, re.sub("[ /]", "-", issuer.strip()), counties)


def read_header(line, now):
    """An alert from the decoder's text, or None."""
    m = HEADER.search(line)
    if not m:
        return None
    counties = tuple(dict.fromkeys(m[3][1:].split("-")))
    return build(m[2], *map(int, (m[6], m[7], m[8], m[4], m[5])), m[9], counties, now)


def whole(codes):
    """A first digit other than 0 means part of a county. Count the whole one."""
    return {"0" + c[1:] for c in codes}


def unsigned(text):
    return re.sub(r" \[D1:[0-9a-f]{32}\]$", "", text)


def combine(a, b):
    """Two copies of one alert that name different counties."""
    counties = tuple(dict.fromkeys((*a.counties, *b.counties)))
    more = max(
        (c.more - len(whole(counties) - whole(c.counties)) for c in (a, b)), default=0
    )
    return a._replace(counties=counties, more=max(0, more))


def read_message(text, now, checked=True):
    """An alert someone passed along, or None."""
    m = TRAILER.search(text)
    if not m or not text.upper().startswith("#WEATHER "):
        return None
    counties = tuple(m[8].split())
    found = build(m[1], *map(int, (m[2], m[3], m[4], m[5], m[6])), m[7], counties, now)
    # Nobody passes along an alert from another day. It's mistyped or made up.
    if not found or checked and abs(found.start - now) > 86400:
        return None
    more = re.search(r" \+(\d{1,2}) more$", text[: m.start()])
    return found._replace(more=int(more[1])) if more else found


def clock(at, now):
    at, now = (datetime.fromtimestamp(t, LOCAL) for t in (at, now))
    text = f"{at.hour % 12 or 12}:{at:%M %p}"
    return text if at.date() == now.date() else f"{at:%a} {text}"


def repair(copies):
    """Every alert is sent three times. Take each letter that at least two copies agree on."""
    if len(copies) != 3 or len({len(c) for c in copies}) != 1:
        return ""
    voted = [max(set(letters), key=letters.count) for letters in zip(*copies)]
    if any(letters.count(v) < 2 for v, letters in zip(voted, zip(*copies))):
        return ""
    return "".join(voted)


def write_message(alert, chosen, now, drill=False):
    """The report to send, or None if it covers none of the chosen counties."""
    codes = sorted(whole(alert.counties) & set(chosen))
    # A code of zeros is everywhere; a state's code with no county is the whole state.
    if whole(alert.counties) & EVERYWHERE:
        codes = sorted(chosen)
    start = datetime.fromtimestamp(alert.start, timezone.utc)
    for count in range(len(codes), 0, -1):
        names = ", ".join(COUNTIES[c]["name"] for c in codes[:count])
        more = f" +{len(codes) - count} more" if count < len(codes) else ""
        text = (
            f"#WEATHER NOLOC | {'DRILL ' * drill}{alert.title} until {clock(alert.end, now)}: {names}{more} "
            f"[SAME {alert.event} {start:%j%H%M}+{alert.minutes // 60:02}{alert.minutes % 60:02} "
            f"{alert.issuer} {' '.join(codes[:count])}]"
        )
        if len(text.encode()) <= BYTES:
            return text
    return None


def program(name):
    """A Mac app opened from Finder doesn't look where Homebrew puts programs."""
    return shutil.which(name) or shutil.which(
        name, path=os.pathsep.join(("/opt/homebrew/bin", "/usr/local/bin"))
    )


def surroundings():
    """The packaged Linux app points programs at its own libraries. Undo that for others."""
    env = os.environ.copy()
    if getattr(sys, "frozen", False):
        env.pop("LD_LIBRARY_PATH", None)
        if "LD_LIBRARY_PATH_ORIG" in env:
            env["LD_LIBRARY_PATH"] = env["LD_LIBRARY_PATH_ORIG"]
    return env


class Settings(BaseModel):
    channel: str = "162.550"
    counties: list[str] = ["019153"]
    events: list[str] = SENT_AT_FIRST
    listen: bool = False
    send: bool = False
    online: bool = False


class Weather:
    def __init__(self, store, can_send=False, pretend=True):
        self.store, self.db, self.lock = store, store.db, store.lock
        self.can_send, self.pretend = can_send, pretend
        self.status, self.problem = "Off", ""
        self.audio = 0.0
        self.running = None
        self.online = Online()
        self.copies = deque(maxlen=3)
        with self.lock, self.db:
            self.db.execute(
                "create table if not exists weather_alerts (key text primary key, event text, start real, minutes integer, issuer text, counties text, heard real, sent integer, drill integer, until real)"
            )
            self.db.execute(
                "create table if not exists weather_settings (id integer primary key check(id=1), value text, since real)"
            )
            row = self.db.execute("select value,since from weather_settings").fetchone()
        self.settings = Settings(**json.loads(row[0])) if row else Settings()
        # When the owner turned listening on.
        self.since = row[1] if row else None

    def configure(self, new):
        if new.channel not in CHANNELS:
            raise ValueError("Choose one of the seven weather radio channels.")
        if not new.counties or not set(new.counties) <= set(COUNTIES):
            raise ValueError("Choose at least one Iowa county.")
        if set(new.events) & TESTS or not set(new.events) <= set(EVENTS):
            raise ValueError("Choose alerts from the list. Tests are never sent.")
        if new.send and not self.can_send:
            raise ValueError("Connect a mesh radio before sending alerts.")
        restart = (new.channel, new.listen) != (
            self.settings.channel,
            self.settings.listen,
        )
        if not new.listen:
            self.since = None
        elif self.since is None:
            self.since = time.time()
        with self.lock, self.db:
            self.db.execute(
                "insert or replace into weather_settings values(1,?,?)",
                (new.model_dump_json(), self.since),
            )
            self.settings = new
        if restart:
            self._stop_listening()
        self.start()

    def decoded(self, line, now=None):
        """One line from multimon-ng: a single copy, or an alert two copies agree on."""
        now = now or time.time()
        kind, _, text = line.strip().partition(": ")
        if kind == "EAS":
            self.heard(text, now)
        elif kind == "EAS (part)" and text.startswith("ZCZC"):
            if self.copies and now - self.copies[-1][0] > 10:
                self.copies.clear()
            self.copies.append((now, text))
            self.heard(repair([c for _, c in self.copies]), now)

    def heard(self, line, now=None, drill=False):
        """A whole header. Returns the alert if it was new."""
        now = now or time.time()
        alert = read_header(line, now)
        if not alert:
            return None
        # It was just on the air, so it's in effect. If the times disagree, this computer's
        # clock is wrong: a Raspberry Pi without internet often is. Count from now instead.
        until = alert.end
        if not alert.start - 600 <= now < alert.end:
            until, self.problem = now + alert.minutes * 60, CLOCK
        elif self.problem == CLOCK:
            self.problem = ""
        with self.lock, self.db:
            if not self.db.execute(
                "insert or ignore into weather_alerts values(?,?,?,?,?,?,?,null,?,?)",
                (
                    alert.key,
                    alert.event,
                    alert.start,
                    alert.minutes,
                    alert.issuer,
                    " ".join(alert.counties),
                    now,
                    int(drill),
                    until,
                ),
            ).rowcount:
                return None
            self.db.execute(
                "delete from weather_alerts where heard<? and key!=?",
                (now - 90 * 86400, alert.key),
            )
            self._pass_along(alert, until, now, drill)
        return alert

    def _pass_along(self, alert, until, now, drill):
        s = self.settings
        if (
            not s.send
            or not self.can_send
            or alert.event in TESTS
            or alert.event not in s.events
        ):
            return
        # With a wrong clock, the alert's own start is the better "now" for its words.
        text = write_message(
            alert, s.counties, now if until == alert.end else alert.start, drill
        )
        if text and not self._already_on_mesh(text, now, drill):
            rid = self.store.add(
                text, "You", delivery="Queued", now=now, urgent=until
            )
            self.db.execute(
                "update weather_alerts set sent=? where key=?", (rid, alert.key)
            )

    def _already_on_mesh(self, text, now, drill):
        """Only if others already told everyone we would: another station may cover other counties."""
        ours = read_message(text, now, checked=False)
        told = set()
        for body, created in self._from_mesh(now - 86400):
            theirs = read_message(body, created)
            if theirs and theirs.key == ours.key and ("| DRILL " in body) == drill:
                told |= whole(theirs.counties)
        return whole(ours.counties) <= told

    def _from_mesh(self, since):
        return [
            (unsigned(body), created)
            for body, created in self.db.execute(
                "select body,created from entries where kind='WEATHER' and status!='Declined' and origin='Mesh' and damaged is null and created>?",
                (since,),
            )
        ]

    def active(self, now=None):
        """Alerts in effect, from this receiver and from others on the mesh."""
        now = now or time.time()
        found = {}
        with self.lock:
            rows = self.db.execute(
                "select w.*,e.delivery from weather_alerts w left join entries e on e.id=w.sent where until>?",
                (now,),
            ).fetchall()
            passed = self._from_mesh(now - 100 * 3600)
        for r in rows:
            a = Alert(
                r["event"],
                r["start"],
                r["minutes"],
                r["issuer"],
                tuple(r["counties"].split()),
            )
            found[a.key, bool(r["drill"])] = (
                a,
                r["until"],
                "receiver",
                r["delivery"] or "",
            )
        for body, created in passed:
            a, drill = read_message(body, created), "| DRILL " in body
            if not a or a.end <= now or a.event in TESTS:
                continue
            if (a.key, drill) in found:
                # Stations pass along different counties of the same alert.
                b, until, source, sent = found[a.key, drill]
                a = combine(b, a)
            else:
                until, source, sent = a.end, "mesh", ""
            found[a.key, drill] = (a, until, source, sent)
        shown = [
            dict(
                key=a.key,
                event=a.event,
                title=a.title,
                until=until,
                issuer=a.issuer,
                counties=[c for c in sorted(whole(a.counties)) if c in COUNTIES],
                more=a.more,
                everywhere=bool(whole(a.counties) & EVERYWHERE),
                test=a.event in TESTS,
                source=source,
                sent=sent,
                drill=drill,
                areas=[],
                unlisted=False,
            )
            for (_, drill), (a, until, source, sent) in found.items()
        ]
        chosen = set(self.settings.counties)
        return sorted(
            self.online.add_to(shown, now),
            key=lambda a: (
                a["test"],
                a["drill"],
                not (a["everywhere"] or chosen & set(a["counties"])),
                not a["title"].endswith(("Warning", "Immediate")),
                a["until"],
            ),
        )

    def info(self):
        now = time.time()
        with self.lock:
            last = self.db.execute(
                "select event,heard from weather_alerts order by heard desc limit 1"
            ).fetchone()
        return dict(
            settings=self.settings.model_dump(),
            status=self.status,
            problem=self.problem,
            canSend=self.can_send,
            pretend=self.pretend,
            audio=self.audio or None,
            last=dict(title=EVENTS.get(last[0], last[0]), heard=last[1])
            if last
            else None,
            quiet=bool(
                self.settings.listen
                and now - max(last[1] if last else 0, self.since or now)
                > QUIET_DAYS * 86400
            ),
            checked=self.online.checked or None,
            onlineProblem=self.online.problem,
            alerts=self.active(now),
        )

    # The receiver

    def start(self):
        if self.settings.online:
            self.online.start()
        else:
            self.online.stop()
        if not self.settings.listen or self.running:
            self.status = self.status if self.settings.listen else "Off"
            return
        missing = [n for n in ("rtl_fm", "multimon-ng") if not program(n)]
        if missing:
            self.status = "Not listening"
            self.problem = f"Install {' and '.join(missing)} first."
            return
        self.problem, stop = "", threading.Event()
        self.running = stop
        threading.Thread(target=self._listen, args=(stop,), daemon=True).start()

    def stop(self):
        self.online.stop()
        self._stop_listening()

    def _stop_listening(self):
        if self.running:
            self.running.set()
        self.running, self.status = None, "Off"

    def _listen(self, stop):
        """Restart the receiver whenever it stops, and say so."""
        wait = 2
        while not stop.is_set():
            self.status, began = "Starting", time.monotonic()
            try:
                why = self._receive(stop)
            except OSError as exc:
                why = f"The receiver couldn't start ({type(exc).__name__})."
            if stop.is_set():
                return
            self.status, self.problem = "Not listening", why
            wait = 2 if time.monotonic() - began > 60 else min(wait * 2, 60)
            stop.wait(wait)

    def _receive(self, stop):
        tuner = subprocess.Popen(
            [program("rtl_fm") or "rtl_fm", "-f", self.settings.channel + "M", "-M", "fm", "-s", "22050"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env=surroundings(),
        )
        decoder = subprocess.Popen(
            [program("multimon-ng") or "multimon-ng", "-q", "-v", "1", "-a", "EAS", "-t", "raw", "-"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            env=surroundings(),
        )

        def read():
            for line in decoder.stdout:
                try:
                    self.decoded(line.decode("ascii", "replace"))
                except Exception as exc:
                    # Keep reading. One bad alert mustn't cost us the next.
                    self.problem = f"An alert couldn't be handled ({type(exc).__name__})."

        reader = threading.Thread(target=read, daemon=True)
        reader.start()

        def watch():
            # rtl_fm can hang with its pipe open when the stick is pulled out.
            while not stop.wait(1) and tuner.poll() is None:
                if self.audio and time.time() - self.audio > 20:
                    self.status = "Not listening"
                    tuner.kill()
            if stop.is_set():
                tuner.kill()

        self.audio = time.time()
        threading.Thread(target=watch, daemon=True).start()
        try:
            while not stop.is_set():
                sound = tuner.stdout.read(4410)
                if not sound:
                    break
                self.audio, self.status = time.time(), "Listening"
                if self.problem in (GONE, STOPPED):
                    self.problem = ""
                decoder.stdin.write(sound)
                decoder.stdin.flush()
        except BrokenPipeError:
            return STOPPED
        finally:
            for p in (tuner, decoder):
                p.kill()
                p.wait()
        return GONE


class Drill(BaseModel):
    line: str


def register(app, weather):
    @app.get("/api/weather")
    def info():
        return weather.info()

    @app.get("/api/weather/counties")
    def counties():
        return COUNTIES

    @app.post("/api/weather")
    def change(m: Settings):
        try:
            weather.configure(m)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return weather.info()

    @app.post("/api/weather/drill")
    def drill(m: Drill):
        # With a real radio, a made-up alert would be a false warning.
        if not weather.pretend:
            raise HTTPException(403, "Practice alerts only work in a drill.")
        return bool(weather.heard(m.line, drill=True))
