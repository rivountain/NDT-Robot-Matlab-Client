import asyncio
import websockets
import struct
from cobs import cobs
import numpy as np


async def send_command(host, path, message_hex=None, raw_bytes=None):
    uri = f"ws://{host}:8081/{path}"
    async with websockets.connect(uri) as websocket:
        if message_hex:
            # Handle COBS commands (Sample, Lower, Raise)
            msg = cobs.encode(bytes.fromhex(message_hex)) + b'\x00'
            await websocket.send(msg)
            if path == "sensor":
                received = False
                data = b""
                while not received:
                    response = await websocket.recv()
                    for byte in response:
                        if 0 != len(data) or b"\x00" != byte:
                            data += byte.to_bytes(1, "little")
                            received = 0 == data[-1]
                try:
                    decoded = cobs.decode(data.strip(b'\x00'))
                except Exception as e:
                    raise Exception("Data len:", len(data), "Data end:", data[-1], "Exception:", e)
                # print("yeah")
                # Convert to numpy array (matching your original logic)
                return np.frombuffer(decoded, dtype=np.uint8).astype(np.float32).tolist()
        elif raw_bytes:
            # Handle Drive/ (struct.pack doubles)
            await websocket.send(bytes(raw_bytes))
    return True

def sample_sensor(host):
    return asyncio.run(send_command(host, "sensor", "AA5501"))

def move_stepper(host, direction):
    cmd = "AA5503" if direction == "lower" else "AA5504"
    return asyncio.run(send_command(host, "stepper", cmd))

def drive_robot(host, speed, angular):
    # Pack as two little-endian doubles (<dd)
    raw = struct.pack("<dd", float(speed), float(angular))
    return asyncio.run(send_command(host, "drive", raw_bytes=raw))

if __name__ == "__main__":
    
    sample_sensor("192.168.0.199")