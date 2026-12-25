"""Feed real FromRadio bytes through the pinned Meshtastic callback."""

from types import SimpleNamespace

import pytest
from meshtastic.mesh_interface import MeshInterface
from meshtastic.protobuf import mesh_pb2

from station.radio import QueueObserver, Radio
from station.store import Store


class Device(QueueObserver, MeshInterface):
    def __init__(self):
        super().__init__(noProto=True)
        self.sent = []

    def sendText(self, text, channelIndex):
        self.sent.append(text)
        return SimpleNamespace(id=len(self.sent))

    def sendData(self, data, portNum, channelIndex):
        return self.sendText(data, channelIndex)

    def reply(self, pid, result=0, free=3):
        frame = mesh_pb2.FromRadio()
        frame.queueStatus.mesh_packet_id = pid
        frame.queueStatus.res = result
        frame.queueStatus.free = free
        self._handleFromRadio(frame.SerializeToString())


@pytest.fixture
def setup():
    store = Store(":memory:")
    radio = Radio(store, None, 1)
    radio.device = Device()
    yield store, radio, radio.device
    radio.device.close()


@pytest.mark.parametrize("result,expected", [(0, "Handed to radio"), (1, "Refused")])
def test_late_reply(setup, result, expected):
    store, radio, device = setup
    rid = store.add("test", delivery="Queued")
    store.dispatch(lambda p: radio.handoff(p, timeout=0))
    assert store.entries()[0]["delivery"] == "Uncertain"
    device.reply(42)
    radio.settle()
    assert store.entries()[0]["delivery"] == "Uncertain"
    store.update(rid, "Retry")
    device.reply(1, result)
    radio.settle()
    assert store.entries()[0]["delivery"] == expected
    assert not store.dispatch(radio.handoff)


@pytest.mark.parametrize(
    "change,expected",
    [("cancel", "Canceled"), ("disconnect", "Uncertain"), ("resend", "Uncertain")],
)
def test_superseded(setup, change, expected):
    store, radio, device = setup
    rid = store.add("test", delivery="Queued")
    store.dispatch(lambda p: radio.handoff(p, timeout=0))
    if change == "cancel":
        store.update(rid, "Cancel")
    elif change == "disconnect":
        store.end_session()
    else:
        store.update(rid, "Retry")
        store.dispatch(lambda p: radio.handoff(p, timeout=0))
    device.reply(1)
    radio.settle()
    assert store.entries()[0]["delivery"] == expected


def test_late_companion(setup):
    store, radio, device = setup
    store.contacts.act("create", "DRILL", "temporary drill phrase")
    store.add("#INFO NOLOC | queue drill", delivery="Queued", signed=True)
    store.dispatch(lambda p: radio.handoff(p, timeout=0))
    device.reply(1)
    radio.settle()
    assert store.entries()[0]["phase"] == 1
    store.dispatch(lambda p: radio.handoff(p, timeout=0))
    device.reply(1)
    radio.settle()
    assert store.entries()[0]["delivery"] == "Uncertain"
    device.reply(2)
    radio.settle()
    assert store.entries()[0]["delivery"] == "Handed to radio"
    assert isinstance(device.sent[1], bytes)


def test_busy_hold(setup, monkeypatch):
    _, _, device = setup
    now = 100
    monkeypatch.setattr("station.radio.time.monotonic", lambda: now)
    device.reply(0, free=0)
    now += 29
    assert not device._queueHasFreeSpace()
    now += 1
    assert device._queueHasFreeSpace()
    device._queueClaim()
    device.reply(0, free=0)
    assert not device._queueHasFreeSpace()
    device.reply(0, free=1)
    assert device._queueHasFreeSpace()
