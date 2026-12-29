import mimetypes
import time
from contextlib import asynccontextmanager

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

from . import antennas, known, sketches, maps, coverage, layers, reports_file, bitcoin, categories, checks, roles, sync, weather
from .protocol import ROOT, interpret
from .radio import Radio
from .store import Store
from . import backup
from .drill import own_address

# Windows may register JavaScript as text/plain, breaking module loading.
for suffix in (".js", ".mjs"):
    mimetypes.add_type("text/javascript", suffix)
mimetypes.add_type("text/css", ".css")

VERSION = ROOT / "version.txt"
VERSION = VERSION.read_text(encoding="utf-8") if VERSION.exists() else "from source"

SAMPLES = [
    "#WEATHER 41.6102,-93.6475 | Strong winds near Drake",
    "#POWER 41.5815,-93.6515 | Streetlights out",
    "#WATER 41.5902,-93.6055 | Water main repair",
    "#ROAD 41.5845,-93.6155 | Lane closed by the bridge",
    "#HAZARD University Ave | Tree across sidewalk",
    "#FIRE 6th Ave & University Ave | Smoke reported near intersection",
    "Drill channel open. All reports are simulated.",
]


class Limits(BaseModel):
    seconds: int
    meters: int


class Message(BaseModel):
    text: str
    transmit: bool = False
    signed: bool = False


class BackupAction(BaseModel):
    action: str
    password: str = ""
    backup_password: str
    current: str = ""
    expected: str = ""
    confirmation: str = ""
    file: str = ""


class ContactAction(BaseModel):
    action: str
    name: str = ""
    password: str = ""
    pk: str = ""
    code: str = ""


class Group(BaseModel):
    rid: int
    action: str
    other: int | None = None


class Expiry(BaseModel):
    hours: int | None
    category: str | None = None
    rid: int | None = None


class Change(BaseModel):
    action: str
    note: str = ""
    lon: float | None = None
    lat: float | None = None


def make_app(
    path,
    uri=None,
    channel=0,
    demo=False,
    test_mesh=False,
    drill=None,
    *,
    mesh_port=None,
):
    if mesh_port is not None and (
        not test_mesh or drill or not 1 <= mesh_port <= 65535
    ):
        raise ValueError("Custom mesh ports are loopback only")
    if test_mesh:
        if demo or uri:
            raise ValueError("Test mesh requires an isolated workspace")
        path, uri, channel = (
            ":memory:",
            "tcp:" + (drill.host if drill else "127.0.0.1"),
            1,
        )
    store = Store(":memory:" if demo else path)
    if demo:
        if uri:
            raise ValueError("Demo cannot transmit")
        for i, text in enumerate(SAMPLES):
            rid = store.add(
                text,
                "Drill",
                packet=f"1/{i + 1}",
                now=time.time() - (len(SAMPLES) - i) * 95,
            )
            if i in (0, 2):
                store.update(rid, "Verified")
    radio = Radio(store, uri, channel, test_mesh, mesh_port=mesh_port)
    listener = weather.Weather(store, bool(uri), demo or test_mesh)

    @asynccontextmanager
    async def lifespan(app):
        try:
            radio.start()
            listener.start()
            yield
        finally:
            radio.stop.set()
            listener.stop()
            store.sync.stop()
            if drill is not None:
                drill.close()

    app = FastAPI(lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None)

    @app.middleware("http")
    async def local_only(request: Request, call_next):
        host = request.headers.get("host", "")
        if host.split(":")[0] not in ("localhost", "127.0.0.1") or (
            request.method != "GET"
            and (
                request.headers.get("x-decentral") != "1"
                or request.headers.get("origin", "http://" + host) != "http://" + host
            )
        ):
            return JSONResponse({"detail": "Local access only"}, 403)
        response = await call_next(request)
        response.headers["X-Frame-Options"] = "DENY"
        response.headers["Cache-Control"] = "no-store"
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; img-src 'self' data: blob:; worker-src 'self' blob:; style-src 'self' 'unsafe-inline'; connect-src 'self' blob:; frame-ancestors 'none'"
        )
        return response

    reports_file.register(app, store, channel)
    bitcoin.register(app, store.relay, bool(uri))
    categories.register(app, store.categories)
    layers.register(app, store.layers)
    checks.register(app, store.checks, bool(uri))
    roles.register(app, store.roles, bool(uri))
    maps.register(app, store)
    known.register(app, store)
    coverage.register(app, radio, demo)
    weather.register(app, listener)
    sync.register(app, store.sync, demo, own_address)

    @app.get("/api/world")
    def world():
        """A plain outline, for places without a detailed map."""
        return FileResponse(ROOT / "data/world.json", media_type="application/json")

    @app.get("/api/map")
    def basemap():
        return FileResponse(
            ROOT / "data/metro.json.gz",
            media_type="application/json",
            headers={"Content-Encoding": "gzip"},
        )

    @app.get("/api/state")
    def state(selected: int | None = None):
        return {
            "entries": store.entries(selected),
            "coverage": radio.coverage.summary(),
            "antennas": antennas.samples(time.time())
            if demo
            else antennas.listing(radio.device),
            "bitcoin": store.relay.counts(),
            "mapHome": store.maps.home,
            "regions": list(store.maps.infos.values()),
            "lifetimes": store.lifetimes(),
            "categories": store.categories.listing(),
            "limits": store.limits,
            "weather": listener.info(),
            "version": VERSION,
            "status": radio.status,
            "channel": channel,
            "demo": demo,
            "radio": bool(uri),
            "testMesh": test_mesh,
            "phone": f"{drill.host} · {drill.count()} peers" if drill else "",
        }

    @app.post("/api/group")
    def group(m: Group):
        try:
            store.group(m.rid, m.action, m.other)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return True

    @app.post("/api/expiry")
    def expiry(m: Expiry):
        try:
            store.expiry(m.hours, m.category, m.rid)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return True

    @app.post("/api/limits")
    def limits(m: Limits):
        try:
            store.set_limits(m.seconds, m.meters)
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from exc
        return store.limits

    @app.post("/api/identity-file")
    def identity_file(m: BackupAction):
        if demo or test_mesh:
            raise HTTPException(400, "Identity files are disabled in drills.")
        with store.lock, store.db:
            try:
                if m.action == "export":
                    return backup.export_file(
                        store.contacts, m.current, m.password, m.backup_password
                    )
                return backup.restore(
                    store.contacts,
                    m.action,
                    m.file,
                    m.backup_password,
                    m.current,
                    m.expected,
                    m.password,
                    m.confirmation,
                )
            except ValueError as exc:
                raise HTTPException(400, str(exc)) from exc

    @app.post("/api/contacts")
    def contacts(m: ContactAction):
        with store.lock, store.db:
            try:
                return store.contacts.act(**m.model_dump())
            except ValueError as exc:
                raise HTTPException(400, str(exc)) from exc

    @app.post("/api/resolve")
    def resolve(m: Message):
        place = m.text.strip()
        if not place or len(place.encode()) > 233:
            raise HTTPException(400, "Enter a location within the message budget.")
        with store.lock:
            reading = interpret("#INFO " + place, store.maps.areas())
        if reading.lon is None or reading.detail:
            return {
                "point": None,
                "note": "Select a map point or enter an unambiguous intersection.",
            }
        return {"point": f"{reading.lat:.5f},{reading.lon:.5f}", "note": reading.note}

    @app.post("/api/messages")
    def message(m: Message):
        if m.transmit and not uri:
            raise HTTPException(400, "No radio configured")
        if len(m.text.encode()) > 165:
            raise HTTPException(400, "Limit is 165 encoded bytes")
        reading = interpret(m.text)
        if (
            m.transmit
            and reading.kind != "CHAT"
            and reading.location != "NOLOC"
            and (
                reading.lon is None
                or "&" in reading.location
                or reading.location == "HERE"
            )
        ):
            raise HTTPException(400, "Send coordinates or NOLOC for radio reports.")
        if reading.kind == "SOS":
            raise HTTPException(400, "SOS is unavailable. This app cannot summon help.")
        try:
            return store.add(
                m.text, "You", signed=m.signed, delivery="Queued" if m.transmit else ""
            )
        except ValueError as e:
            raise HTTPException(400, str(e))

    @app.post("/api/entries/{rid}")
    def change(rid: int, m: Change):
        try:
            store.update(rid, m.action, m.lon, m.lat, m.note)
        except ValueError as e:
            raise HTTPException(400, str(e))
        return True

    sketches.register(app, store)
    app.mount("/", StaticFiles(directory=ROOT / "web/dist", html=True, check_dir=False))
    return app
