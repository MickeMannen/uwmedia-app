"""Parity fixture for the FIT heart-rate merge (spec §10.18, roadmap E2):
what the Python FIT SDK (garmin_fit_sdk, the one the Python app decodes
with, `Decoder.read()` with its defaults) makes of a heart-rate strap's
stored `hr` messages: the `heart_rate` it puts on each record.

Every file is invented here and written with the SDK's own Encoder: no
person's dive log, no device serial. The file bytes are part of the
fixture (base64), so the Dart test reads exactly what Python read.

Needs only the SDK, not the Python app (the app's own part, reading
`heart_rate` off each record, is in garmin.json). With the Python repo's
interpreter, or any Python that has garmin-fit-sdk 21.221.0:

    PYTHONDONTWRITEBYTECODE=1 $PYTHON_REPO/.venv/bin/python -B \
        $APP_REPO/tool/python_reference/fit_hr_fixture.py \
        > $APP_REPO/test/fixtures/python_reference/dives/fit_hr.json
"""
import base64
import json
import random
import sys
from importlib.metadata import version

from garmin_fit_sdk import Decoder, Encoder, Stream

T0 = 1_150_000_000  # FIT seconds, 2026-06-10 UTC; invented
UTC_OFFSET_S = 8 * 3600


def head(encoder, start, seconds):
    encoder.write_mesg({"mesg_num": 0, "type": 4, "manufacturer": 1, "product": 4518, "time_created": start})
    encoder.write_mesg({"mesg_num": 34, "timestamp": start, "local_timestamp": start + UTC_OFFSET_S,
                        "total_timer_time": float(seconds), "num_sessions": 1})
    encoder.write_mesg({"mesg_num": 18, "timestamp": start + seconds, "start_time": start,
                        "total_elapsed_time": float(seconds), "sport": 53})


def record(encoder, stamp, depth, heart_rate=None):
    mesg = {"mesg_num": 20, "depth": depth, "temperature": 28}
    if stamp is not None:
        mesg["timestamp"] = stamp
    if heart_rate is not None:
        mesg["heart_rate"] = heart_rate
    encoder.write_mesg(mesg)


def pack12(ticks):
    """Eight 12-bit values in twelve bytes, lowest bits first."""
    bits = 0
    for i, tick in enumerate(ticks):
        bits |= (tick & 0xFFF) << (12 * i)
    return [(bits >> (8 * i)) & 0xFF for i in range(len(ticks) * 12 // 8)]


def strap(encoder, stamp, beats, fraction=None, time256=None, first_event=None):
    """The messages of a strap that stored `beats` (seconds on the strap's
    own clock, bpm): one with the time of the first beat, then eight beats
    a message with 12-bit event times."""
    (event, bpm), rest = beats[0], beats[1:]
    anchor = {"mesg_num": 132, "timestamp": stamp, "filtered_bpm": bpm,
              "event_timestamp": event if first_event is None else first_event}
    if fraction is not None:
        anchor["fractional_timestamp"] = fraction
    if time256 is not None:
        anchor["time256"] = time256
    encoder.write_mesg(anchor)
    for i in range(0, len(rest) - len(rest) % 8, 8):
        group = rest[i:i + 8]
        encoder.write_mesg({"mesg_num": 132, "filtered_bpm": [b for _, b in group],
                            "event_timestamp_12": pack12([round(e * 1024) for e, _ in group])})


def beats_of(rng, start_event, seconds, bpm_of, dropouts=()):
    """Beats from `start_event` on for `seconds`, the rate from `bpm_of`
    (seconds in), none inside `dropouts` (from, to)."""
    out = []
    at = 0.0
    while at < seconds:
        bpm = bpm_of(at)
        if not any(a <= at < b for a, b in dropouts):
            out.append((round((start_event + at) * 1024) / 1024, int(bpm)))
        at += 60.0 / bpm * rng.uniform(0.97, 1.03)
    return out


def case_plain():
    """Records every second without a heart rate; the strap's messages
    after them, as a strap that forwards after the dive."""
    rng = random.Random(1)
    e = Encoder()
    head(e, T0, 120)
    for i in range(121):
        record(e, T0 + i, 5.0 + i / 20)
    strap(e, T0 - 2, beats_of(rng, 300.25, 130, lambda t: 80 + 30 * t / 130), fraction=0.5)
    return e


def case_before_records():
    """The strap's messages before the records; records two and three
    seconds apart and two with one time; the strap stops before the dive
    does."""
    rng = random.Random(2)
    e = Encoder()
    head(e, T0, 200)
    strap(e, T0 + 10, beats_of(rng, 4000.0, 150, lambda t: 100 - 20 * t / 150), fraction=0.25)
    stamp = T0
    for i in range(90):
        record(e, stamp, 12.0)
        stamp += (1, 2, 3, 0, 1)[i % 5]
    return e


def case_own_heart_rate():
    """Records with the watch's own heart rate and a strap as well: the
    strap's replaces it where it has beats."""
    rng = random.Random(3)
    e = Encoder()
    head(e, T0, 90)
    for i in range(91):
        record(e, T0 + i, 8.0, heart_rate=60 + i % 7)
    strap(e, T0 + 20, beats_of(rng, 77.0, 40, lambda t: 120), fraction=0.0)
    return e


def case_dropouts():
    """A strap that lost contact for 3 s, for 12 s and for 40 s."""
    rng = random.Random(4)
    e = Encoder()
    head(e, T0, 180)
    for i in range(181):
        record(e, T0 + i, 15.0)
    strap(e, T0, beats_of(rng, 10.0, 180, lambda t: 70 + 40 * (t % 60) / 60,
                          dropouts=((20, 23), (50, 62), (100, 140))), fraction=0.75)
    return e


def case_time256():
    """The first message gives its fraction of a second as time256."""
    rng = random.Random(5)
    e = Encoder()
    head(e, T0, 60)
    for i in range(61):
        record(e, T0 + i, 6.0)
    strap(e, T0, beats_of(rng, 900.5, 70, lambda t: 95), time256=0.5)
    return e


def case_two_anchors():
    """Two stretches of stored beats, each with its own first message."""
    rng = random.Random(6)
    e = Encoder()
    head(e, T0, 150)
    for i in range(151):
        record(e, T0 + i, 9.0)
    strap(e, T0 + 5, beats_of(rng, 50.0, 40, lambda t: 88), fraction=0.125)
    strap(e, T0 + 90, beats_of(rng, 135.0, 50, lambda t: 131), fraction=0.5)
    return e


def case_no_fraction():
    """A first message without a fraction of a second: the SDK's merge
    fails on it and no record gets a heart rate."""
    rng = random.Random(7)
    e = Encoder()
    head(e, T0, 30)
    for i in range(31):
        record(e, T0 + i, 6.0)
    strap(e, T0, beats_of(rng, 12.0, 30, lambda t: 90))
    return e


def case_first_event_apart():
    """A first message whose event time is not where the 12-bit ones go
    on from: they count on from it all the same."""
    rng = random.Random(8)
    e = Encoder()
    head(e, T0, 30)
    for i in range(31):
        record(e, T0 + i, 6.0, heart_rate=66)
    strap(e, T0, beats_of(rng, 12.0, 30, lambda t: 90), fraction=0.5, first_event=3.5)
    return e


def case_event_before_anchor():
    """A beat timed before the first message's: the SDK refuses the lot."""
    e = Encoder()
    head(e, T0, 20)
    for i in range(21):
        record(e, T0 + i, 6.0, heart_rate=64)
    e.write_mesg({"mesg_num": 132, "timestamp": T0, "fractional_timestamp": 0.5, "filtered_bpm": 80,
                  "event_timestamp": 20.0})
    for i in range(1, 12):
        e.write_mesg({"mesg_num": 132, "filtered_bpm": 80 + i, "event_timestamp": (10.0 if i == 6 else 20.0 + i)})
    return e


def case_anchor_with_two_events():
    """A message with a time and two beats: the SDK refuses the lot."""
    e = Encoder()
    head(e, T0, 20)
    for i in range(21):
        record(e, T0 + i, 6.0)
    e.write_mesg({"mesg_num": 132, "timestamp": T0, "fractional_timestamp": 0.5, "filtered_bpm": 80,
                  "event_timestamp": 20.0})
    for i in range(1, 6):
        e.write_mesg({"mesg_num": 132, "filtered_bpm": 80 + i, "event_timestamp": 20.0 + i})
    e.write_mesg({"mesg_num": 132, "timestamp": T0 + 6, "fractional_timestamp": 0.5, "filtered_bpm": [90, 91],
                  "event_timestamp": [26.0, 27.0]})
    return e


def case_uneven_message():
    """A message with more beats than event times."""
    e = Encoder()
    head(e, T0, 20)
    for i in range(21):
        record(e, T0 + i, 6.0)
    e.write_mesg({"mesg_num": 132, "timestamp": T0, "fractional_timestamp": 0.5, "filtered_bpm": 80,
                  "event_timestamp": 2.0})
    e.write_mesg({"mesg_num": 132, "filtered_bpm": [80, 81, 82, 83, 84, 85, 86, 87, 88, 89],
                  "event_timestamp_12": pack12([round((2.0 + 0.7 * i) * 1024) for i in range(1, 9)])})
    return e


def case_record_without_time():
    """A record without a timestamp in the middle: the SDK's merge stops
    there, with the records before it done."""
    rng = random.Random(9)
    e = Encoder()
    head(e, T0, 60)
    for i in range(61):
        record(e, None if i == 30 else T0 + i, 6.0)
    strap(e, T0, beats_of(rng, 1.0, 70, lambda t: 101), fraction=0.5)
    return e


def case_no_strap():
    """No hr messages: the records' own heart rate stays."""
    e = Encoder()
    head(e, T0, 20)
    for i in range(21):
        record(e, T0 + i, 6.0, heart_rate=70 + i if i % 4 else None)
    return e


def case_full_event_times():
    """Every message with full event times and no 12-bit ones, one beat a
    message, with a time and fraction on each."""
    e = Encoder()
    head(e, T0, 40)
    for i in range(41):
        record(e, T0 + i, 6.0)
    for i in range(60):
        e.write_mesg({"mesg_num": 132, "timestamp": T0 + i * 3 // 4, "fractional_timestamp": (i * 3 % 4) / 4,
                      "filtered_bpm": 75 + i % 9, "event_timestamp": 20.0 + i * 0.75})
    return e


def case_wrong_checksum():
    """The plain file with a wrong checksum: the SDK reads the messages,
    reports the checksum and merges nothing."""
    data = bytearray(case_plain().close())
    data[-1] ^= 0x55
    return bytes(data)


def case_two_files():
    """Two FIT files one after the other, each with records and a strap's
    messages: merged as one list of each."""
    rng = random.Random(10)
    first = Encoder()
    head(first, T0, 40)
    for i in range(41):
        record(first, T0 + i, 6.0)
    strap(first, T0, beats_of(rng, 500.0, 45, lambda t: 84), fraction=0.5)
    second = Encoder()
    for i in range(41):
        record(second, T0 + 60 + i, 7.0)
    strap(second, T0 + 60, beats_of(rng, 560.0, 45, lambda t: 126), fraction=0.5)
    return bytes(first.close()) + bytes(second.close())


CASES = [case_plain, case_before_records, case_own_heart_rate, case_dropouts, case_time256, case_two_anchors,
         case_no_fraction, case_first_event_apart, case_event_before_anchor, case_anchor_with_two_events,
         case_uneven_message, case_record_without_time,
         case_no_strap, case_full_event_times, case_wrong_checksum, case_two_files]


def run(case):
    made = case()
    data = made if isinstance(made, bytes) else bytes(made.close())
    messages, errors = Decoder(Stream.from_byte_array(bytearray(data))).read()
    hr = messages.get("hr_mesgs", [])
    return {
        "name": case.__name__.removeprefix("case_"),
        "what": " ".join(case.__doc__.split()),
        "fit_base64": base64.b64encode(data).decode("ascii"),
        "errors": [f"{type(error).__name__}: {error}" for error in errors],
        "hr_mesgs": len(hr),
        # The event times the SDK makes of the 12-bit ones, per message.
        "event_timestamps": [m.get("event_timestamp") for m in hr],
        "fractional_timestamps": [m.get("fractional_timestamp") for m in hr],
        "heart_rates": [m.get("heart_rate") for m in messages.get("record_mesgs", [])],
    }


if __name__ == "__main__":
    json.dump({"sdk": version("garmin-fit-sdk"), "cases": [run(case) for case in CASES]}, sys.stdout, indent=1)
    sys.stdout.write("\n")
