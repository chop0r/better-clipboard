#!/usr/bin/env python3
"""Exercise two packaged helpers over loopback without printing pairing secrets.

Run from the repository root after ./build.sh. Python standard library only.
This verifies the transport, not either platform's UI, history or paste action.
"""
import base64
import json
from pathlib import Path
import queue
import struct
import subprocess
import threading
import zlib

HELPER = Path(__file__).resolve().parents[1] / 'Better Clipboard.app/Contents/MacOS/BetterClipboardLink'


class Helper:
    def __init__(self):
        self.process = subprocess.Popen(
            [str(HELPER)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            text=True, encoding='utf-8',
        )
        self.events = queue.Queue()
        threading.Thread(target=self.read_events, daemon=True).start()

    def read_events(self):
        for line in self.process.stdout:
            self.events.put(json.loads(line))

    def send(self, **message):
        self.process.stdin.write(json.dumps(message) + '\n')
        self.process.stdin.flush()

    def event(self, expected):
        message = self.events.get(timeout=8)
        assert message['Type'] == expected, (
            f"Expected {expected}, got {message['Type']}: {message.get('Text')}"
        )
        return message

    def stop(self):
        self.process.terminate()
        self.process.wait(timeout=5)
        self.process.stdin.close()
        self.process.stdout.close()


def png_chunk(kind, data):
    return (struct.pack('!I', len(data)) + kind + data
            + struct.pack('!I', zlib.crc32(kind + data)))


def main():
    png = (b'\x89PNG\r\n\x1a\n'
           + png_chunk(b'IHDR', struct.pack('!2I5B', 2, 2, 8, 2, 0, 0, 0))
           + png_chunk(b'IDAT', zlib.compress(b'\0\xff\0\0\0\xff\0' * 2))
           + png_chunk(b'IEND', b''))
    helpers = []
    try:
        for _ in range(3):
            helpers.append(Helper())
        server, client, intruder = helpers
        server.send(Type='listen', Address='127.0.0.1:0')
        invitation = server.event('invite')['Invite']
        info = json.loads(base64.urlsafe_b64decode(invitation[4:] + '==='))
        info['Pin'] = '00' * 32
        bad = 'BC1-' + base64.urlsafe_b64encode(json.dumps(info).encode()).decode().rstrip('=')
        intruder.send(Type='pair', Invite=bad)
        intruder.event('error')
        print('PASS certificate pin mismatch rejected')

        client.send(Type='pair', Invite=invitation)
        server.event('connected')
        client.event('connected')
        print('PASS pairing')
        intruder.send(Type='pair', Invite=invitation)
        intruder.event('error')
        print('PASS used invitation rejected')

        for sender, receiver, direction in [(server, client, 'A→B'), (client, server, 'B→A')]:
            text = ('Привет, мир! Ёжик — ' + direction + ' 🧪\nВторая строка').encode()
            for kind, payload in [('text', text), ('png', png)]:
                sender.send(Type='send', Kind=kind, Data=base64.b64encode(payload).decode())
                sender.event('sent')
                message = receiver.event('received')
                assert message['Kind'] == kind
                assert base64.b64decode(message['Data']) == payload
                print('PASS', direction, kind, 'exact bytes')

        server.stop()
        helpers.remove(server)
        client.event('disconnected')
        print('PASS peer exit disconnect')
        client.send(Type='send', Kind='text', Data=base64.b64encode(b'after disconnect').decode())
        client.event('error')
        print('PASS cannot send after disconnect')
    finally:
        for helper in helpers:
            helper.stop()


if __name__ == '__main__':
    main()
