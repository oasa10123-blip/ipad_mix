# Architecture

## Runtime layers

1. **MixerCore** — platform-independent routing and control state.
2. **AudioEngine** — AVAudioEngine or Core Audio render graph, block processing,
   device I/O, clocking, metering, and latency reporting.
3. **InterfaceManager** — USB-C and Lightning discovery through AVAudioSession
   and external device route APIs.
4. **ControlServices** — Core MIDI, Network MIDI, LAN WebSocket/HTTP, and
   local WebSocket keyboard control.
5. **SwiftUI** — iPad mixer console, routing view, effects, scenes, and settings.

## Audio graph

```text
Interface inputs
  -> input buses
  -> channel gain / pan / EQ / dynamics
  -> effects sends
  -> main and auxiliary buses
  -> AUv3 / DSP graph
  -> output buses
  -> Interface outputs
```

## Control data

Mixer controls use a normalized command envelope independent of transport:

```json
{
  "channel": "uuid",
  "parameter": "gainDb",
  "value": -3.5,
  "source": "midi",
  "sequence": 42
}
```

## Transport policy

- MIDI and keyboard events convert to `ControlChange` commands.
- LAN and WebSocket commands are authenticated and rate-limited.
- Audio state changes stay on the audio/app boundary rather than crossing it per
  sample.
- Scenes capture non-UI mixer state and apply atomically.
- AUv3 extensions run out-of-process where the host permits it.

## Platform constraints

- The Lightning adapter or interface must expose a compatible Core Audio device.
- USB-C availability varies by iPad model and iPadOS configuration.
- Low-latency professional I/O is not guaranteed over all hubs and adapters.
- MIDI-over-LAN and WebSocket are control transports; real-time audio uses
  Core Audio device paths and not WebSocket.
