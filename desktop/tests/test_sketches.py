import pytest
from fastapi.testclient import TestClient

from station.api import make_app

A = [-93.62, 41.59]
B = [-93.63, 41.60]


def client(path, demo=False):
    return TestClient(
        make_app(path, demo=demo),
        base_url="http://localhost",
        headers={"x-decentral": "1"},
    )


def test_local_only(tmp_path):
    path = tmp_path / "map.sqlite"
    with client(path) as c:
        for kind, points in [("note", [A]), ("line", [A, B])]:
            response = c.post(
                "/api/sketches",
                json=dict(kind=kind, title="Local drill", points=points),
            )
            assert response.status_code == 200
        assert "Local drill" not in c.get("/api/state").text
        assert c.get("/api/state").json()["entries"] == []
    with client(path) as c:
        line, note = c.get("/api/sketches").json()
        assert line["points"] == [A, B]
        assert c.post(
            "/api/sketches/" + str(note["id"]),
            json={"action": "rename", "title": "Edited"},
        ).is_success
        assert c.post(
            "/api/sketches/" + str(line["id"]), json={"action": "delete"}
        ).is_success
        assert c.get("/api/sketches").json() == [{**note, "title": "Edited"}]
    with client(path, demo=True) as c:
        assert c.get("/api/sketches").json() == []


@pytest.mark.parametrize(
    "kind,points",
    [("note", [A, B]), ("line", [A, A]), ("line", [A]), ("note", [[0, 91]])],
)
def test_reject_bad_geometry(kind, points):
    with client(":memory:") as c:
        assert (
            c.post(
                "/api/sketches", json=dict(kind=kind, title="Drill", points=points)
            ).status_code
            == 400
        )
        assert (
            c.post(
                "/api/sketches",
                json=dict(kind="note", title="Drill", points=[A], transmit=True),
            ).status_code
            == 422
        )
