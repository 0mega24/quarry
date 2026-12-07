#!/usr/bin/env python3
# Runs one shell command on a testbed node through its serial console, for when SSH is down.
# Run on vector: console.py VMID USER PASSWORD COMMAND. Prints what the console printed.
import socket
import sys
import time

vmid, user, password, command = sys.argv[1:5]
s = socket.socket(socket.AF_UNIX)
s.connect(f"/var/run/qemu-server/{vmid}.serial0")
s.settimeout(1)


def read_for(seconds):
    out = b""
    end = time.time() + seconds
    while time.time() < end:
        try:
            out += s.recv(65536)
        except socket.timeout:
            pass
    return out.decode(errors="replace")


s.send(b"\r\n")
read_for(2)
s.send(user.encode() + b"\r\n")
read_for(2)
s.send(password.encode() + b"\r\n")
read_for(3)
s.send(b"stty cols 200; " + command.encode() + b"; exit\r\n")
print(read_for(8))
