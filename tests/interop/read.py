"""Compares what segyio and ObsPy read from make.nim's files (its header: how to run both).
Exit 1 and a FAIL line: a form that must open does not or differs. A form refused today
never fails: a CHANGED line says that it opens now or is refused in other words.
Seen to fail with: the last sample of trace 10 NaN, the interval of trace 1 alone, two trace
codes swapped, a trace cut off, a channel file missing, a form's file missing.
"""
import os
import sys
import warnings
from pathlib import Path

import numpy as np

warnings.filterwarnings("ignore")  # the readers' own notices
import segyio
from obspy.io.segy.segy import _read_segy

CODES = [21, 257, 258, 19, 18, 261, 262, 263, 264, 20]
INTERVAL_US = 500  # of the synthetic shot
NO_SEGYIO = "trace count inconsistent with file size, trace lengths possibly of non-uniform"
NO_OBSPY = "Extended textual headers are not yet supported. Please contact the developers."
# form: what segyio and ObsPy say when they refuse it; None where it must open
FORMS = {
    "default": (NO_SEGYIO, NO_OBSPY),
    "default_plain": (NO_SEGYIO, NO_OBSPY),
    "rev1_block": (None, NO_OBSPY),
    "rev1_plain": (None, None),
    "rev0_plain": (None, None),
}


def with_segyio(path):
    with segyio.open(path, "r", ignore_geometry=True) as f:
        traces = [f.trace[i].copy() for i in range(f.tracecount)]
        codes = [h[segyio.TraceField.TraceIdentificationCode] for h in f.header]
        trace_intervals = [h[segyio.TraceField.TRACE_SAMPLE_INTERVAL] for h in f.header]
        return traces, f.bin[segyio.BinField.Interval], codes, trace_intervals


def with_obspy(path):
    f = _read_segy(path)
    codes = [t.header.trace_identification_code for t in f.traces]
    interval = f.binary_file_header.sample_interval_in_microseconds
    # SEG-Y stores this field in microseconds.
    trace_intervals = [t.header.sample_interval_in_ms_for_this_trace for t in f.traces]
    return [t.data for t in f.traces], interval, codes, trace_intervals


def differences(traces, interval, codes, trace_intervals, channels):
    wrong = []
    if len(traces) != len(CODES):
        wrong.append(f"{len(traces)} traces, not {len(CODES)}")
    if interval != INTERVAL_US:
        wrong.append(f"interval {interval} us, not {INTERVAL_US}")
    if codes != CODES:
        wrong.append(f"trace codes {codes}, not {CODES}")
    for i, trace_interval in enumerate(trace_intervals, start=1):
        if trace_interval != INTERVAL_US:
            wrong.append(f"trace {i} interval {trace_interval} us, not {INTERVAL_US}")
    if len(channels) != len(traces):
        return wrong + [f"{len(channels)} channel files for {len(traces)} traces"]
    for i, (got, want) in enumerate(zip(traces, channels)):
        if not np.array_equal(got, want):
            wrong.append(f"samples of channel {i} (trace {i + 1}) differ")
    return wrong


def check(name, read, path, refusal, channels):
    """Prints what came of one reader and one file; True when that is a failure."""
    try:
        got = read(path)
    except Exception as e:  # whatever a reader raises is its refusal
        said = f"{type(e).__name__}: {e}"
        if refusal is None:
            print(f"FAIL: {name}: does not open: {said}")
        elif str(e) == refusal:
            print(f"refused: {name}: {said}")
        else:
            print(f"::warning::CHANGED: {name}: refuses in other words: {said}")
        return refusal is None
    wrong = differences(*got, channels)
    if refusal:
        print(f"::warning::CHANGED: {name}: opens now: {'; '.join(wrong) or 'all equal'}")
        return False
    print(f"FAIL: {name}: {'; '.join(wrong)}" if wrong else f"equal: {name}")
    return bool(wrong)


def main(folder):
    channels = [np.fromfile(path, "<f4") for path in sorted(Path(folder).glob("ch*.f32"))]
    failed = False
    for form, refusals in FORMS.items():
        path = f"{folder}/{form}.sgy"
        if not os.path.isfile(path):  # else a missing file would pass as a refusal
            sys.exit(f"FAIL: {form}: no file {path}")
        for read, refusal in zip((with_segyio, with_obspy), refusals):
            failed |= check(f"{form}, {read.__name__[5:]}", read, path, refusal, channels)
    return int(failed)


sys.exit(main(sys.argv[1]))
