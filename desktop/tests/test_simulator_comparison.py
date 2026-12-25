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
    with pytest.raises(SystemExit, match="Send"):
        check_signed(phone, [row | dict(delivery="Queued")])
