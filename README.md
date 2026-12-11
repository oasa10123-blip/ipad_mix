# iPad Digital Mixer

A digital mixing system for iPadOS 18 with USB-C and Lightning audio interfaces,
Core MIDI, LAN control, WebSocket keyboard control, AUv3 processing, and
low-latency in-device DSP.

## Status

Phase one includes a minimal AVAudioEngine passthrough with per-channel input
selection, gain, pan, mute, a configurable 32–1024 frame I/O buffer, and live session
metrics. Audio processing uses a preallocated C11-atomic ring buffer and
lock-free channel controls; actual device timing may differ from the requested
48 kHz setting and the actual buffer are reported in the app.

## Core features

- Multi-channel input and output routing
- Channel gain, mute, solo, pan, and effects sends
- Parametric EQ and dynamics-ready DSP model
- Core MIDI and Network MIDI control
- WebSocket keyboard/control bridge
- LAN HTTP/WebSocket remote control
- AUv3 insert and harmonizer support
- iPad USB-C and Lightning audio interface discovery
- Scene recall and automation-ready state

## Project layout

```text
Sources/MixerCore/     Pure-Swift mixer models and routing logic
Tests/MixerCoreTests/ Unit tests for mixer behavior
docs/                  Architecture and implementation notes
iPadMixer/            Native iPad app source (next milestone)
```

## Requirements

- iPadOS 18 or later
- Xcode 16 or later on macOS
- Swift 6
- Apple Developer account for device and App Store builds

## Build the core package

```sh
swift test
```
