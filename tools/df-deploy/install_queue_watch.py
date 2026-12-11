#!/usr/bin/env python3
"""Drain queued installs on Apple device-pairing service changes."""
import logging
import contextlib
import json
import os
import queue
import select
import subprocess
import threading
import time
from pathlib import Path

SERVICE = '_remotepairing._tcp.'
QUIET_SECONDS = 4
CAPACITY_DIRECTORY = Path.home() / 'Library/Application Support/StorageGuard'


def capacity_signature(path):
    try:
        state = json.loads(path.read_text())
        return tuple(sorted(f'{key}:{row.get("readyAt")}' for key, row in state.get('capacityWaits', {}).items()
                            if row.get('consumer') == 'deletefix' and row.get('state') == 'ready'))
    except (OSError, ValueError, AttributeError):
        return ()


def capacity_events(stopping, wake):
    CAPACITY_DIRECTORY.mkdir(parents=True, exist_ok=True)
    previous = ()
    descriptor = os.open(CAPACITY_DIRECTORY, os.O_RDONLY)
    try:
        with contextlib.closing(select.kqueue()) as events:
            events.control([select.kevent(descriptor, filter=select.KQ_FILTER_VNODE,
                           flags=select.KQ_EV_ADD | select.KQ_EV_CLEAR,
                           fflags=select.KQ_NOTE_WRITE)], 0, 0)
            while not stopping.is_set():
                current = capacity_signature(CAPACITY_DIRECTORY / 'state.json')
                if current != previous:
                    previous = current
                    if current:
                        wake.put('capacity')
                events.control([], 1, None)
    finally:
        os.close(descriptor)


def open_capacity_consumer():
    app = Path('/Applications/Delete Fix.app')
    verified = subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', str(app)],
                              capture_output=True, timeout=60)
    if verified.returncode:
        raise RuntimeError('Delete Fix verification failed; capacity receiver not opened')
    subprocess.run(['/usr/bin/open', '-g', '-a', str(app)], check=True, timeout=15)


def usb_iphone_present():
    try:
        out = subprocess.run(['/usr/sbin/ioreg', '-p', 'IOUSB', '-w0'], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    return any(k in out for k in ('iPhone', 'iPad'))


def usb_events(stopping, wake):
    """Wake the drain on USB attach (Bonjour alone misses wired connections)."""
    previous = usb_iphone_present()
    while not stopping.wait(5):
        current = usb_iphone_present()
        if current is None:
            continue
        if current and not previous:
            logging.info('USB iPhone attached')
            wake.put(None)
        previous = current


AUTO_RECHECK_SECONDS = 90
LAST_BYPRODUCT_CLEANUP = 0


def auto_events(stopping, wake):
    """Re-check projects that were skipped, and run periodic 3-day byproduct cleanup."""
    global LAST_BYPRODUCT_CLEANUP
    while not stopping.wait(AUTO_RECHECK_SECONDS):
        now = time.time()
        if now - LAST_BYPRODUCT_CLEANUP >= 6 * 3600:
            LAST_BYPRODUCT_CLEANUP = now
            try:
                import byproduct_cleaner
                res = byproduct_cleaner.clean_stale_byproducts(max_age_days=3.0)
                if res.get("cleaned_count", 0) > 0:
                    logging.info(
                        "Periodic 3-day byproduct cleaner freed %s GB (%d items)",
                        res["freed_gb"],
                        res["cleaned_count"],
                    )
            except Exception as e:
                logging.warning("Periodic byproduct cleaner exception: %s", e)
        if usb_iphone_present():
            wake.put(None)


def pending_count():
    try:
        rows = json.loads((Path.home() / '.deletefix/install-queue.json').read_text()).values()
        return sum(1 for r in rows if r.get('state') == 'pending')
    except (OSError, ValueError, AttributeError):
        return 0


RETRIES = 4
RETRY_SECONDS = 20


def device_change(line):
    fields = line.split()
    return fields[1] if len(fields) > 2 and fields[1] in ('Add', 'Rmv') and SERVICE in line else None


def main():
    logging.basicConfig(level=logging.INFO, format='%(asctime)s %(message)s')
    wake = queue.Queue()
    stopping = threading.Event()

    def drain_worker():
        from install_queue import drain
        while not stopping.is_set():
            capacity_ready = wake.get() == 'capacity'
            while not stopping.is_set():
                try:
                    capacity_ready = (wake.get(timeout=QUIET_SECONDS) == 'capacity') or capacity_ready
                except queue.Empty:
                    break
            if stopping.is_set():
                break
            try:
                if capacity_ready:
                    logging.info('storage capacity ready: opening verified Delete Fix receiver')
                    open_capacity_consumer()
                logging.info('device event: draining install queue')
                drain()
                for attempt in range(RETRIES):
                    if stopping.is_set() or not pending_count() or not usb_iphone_present():
                        break
                    logging.info('pending installs remain (device not ready?); retry %d/%d', attempt + 1, RETRIES)
                    stopping.wait(RETRY_SECONDS)
                    drain()
                if not stopping.is_set() and usb_iphone_present():
                    import auto_update
                    auto_update.run_once(logging.info)  # committed-newer sources only; busy ones wait
                    drain()
            except Exception:
                logging.exception('install queue drain failed')

    worker = threading.Thread(target=drain_worker, daemon=True)
    worker.start()
    threading.Thread(target=capacity_events, args=(stopping, wake), daemon=True).start()
    threading.Thread(target=auto_events, args=(stopping, wake), daemon=True).start()
    threading.Thread(target=usb_events, args=(stopping, wake), daemon=True).start()
    wake.put(None)  # Process pending work after login even if the phone is already paired.
    browser = subprocess.Popen(
        ['/usr/bin/dns-sd', '-B', '_remotepairing._tcp', 'local.'],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1,
    )
    try:
        for line in browser.stdout:
            event = device_change(line)
            if event:
                logging.info('Bonjour %s: %s', event, line.strip())
                wake.put(None)
    finally:
        stopping.set()
        wake.put(None)
        browser.terminate()
        browser.wait(timeout=5)
        worker.join(timeout=5)


if __name__ == '__main__':
    main()
