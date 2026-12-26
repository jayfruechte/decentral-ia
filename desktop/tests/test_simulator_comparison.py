import sqlite3

import pytest

from compare_simulator import check_signed


def test_require_phone_proof():
    phone = sqlite3.connect(":memory:")
    phone.executescript("""
        create table messages(from_node,packet,text);
        create table reports(from_node,packet,latitude,longitude,details);
        create table signatures(from_node,packet,public_key,observed_at);
        insert into messages values (1,2,'sample');
        insert into reports values (1,2,41.6,-93.6,'test');
    """)
    row = dict(
        origin="You",
        source="App-signed",
        delivery="Simulated",
        id=1,
        body="sample",
        signer="ab" * 32,
        observed=123,
        detail="test",
        lat=41.6,
        lon=-93.6,
    )
    with pytest.raises(SystemExit, match="Missing"):
        check_signed(phone, [row])
    phone.execute(
        "insert into signatures values (1,2,?,123)", (bytes.fromhex(row["signer"]),)
    )
    check_signed(phone, [row])
    for change in (
        dict(observed=124),
        dict(signer="cd" * 32),
        dict(lat=None),
        dict(body="changed"),
    ):
        with pytest.raises(SystemExit, match="Missing"):
            check_signed(phone, [row | change])
    for status in ("Queued", "Sending", "Refused", "Stale", "Uncertain", "Approved"):
        pending = row | {"id": 2, "delivery": status}
        for rows in ([pending], [row, pending], [pending, row]):
            with pytest.raises(
                SystemExit, match=f"incomplete: desktop entry 2 .*{status}"
            ):
                check_signed(phone, rows)
    for status in ("", "Canceled"):
        skipped = row | {"id": 3, "body": "unsent", "delivery": status}
        check_signed(phone, [row, skipped])
        with pytest.raises(SystemExit, match="Send"):
            check_signed(phone, [skipped])

    phone.executescript("""
        create table followups(from_node,packet,body);
        insert into followups values (1,2,'Update ROAD @08197e811ba5cc7c | Clear');
    """)
    update = row | {
        "kind": "CHAT",
        "lat": None,
        "lon": None,
        "detail": "Update ROAD @08197e811ba5cc7c | Clear",
    }
    check_signed(phone, [row, update])
    with pytest.raises(SystemExit, match="Missing"):
        check_signed(phone, [row, update | {"detail": "different"}])
