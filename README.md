# iPad Digital Mixer

A digital mixing system for iPadOS 18 with USB-C and Lightning audio interfaces,
Core MIDI, LAN control, WebSocket keyboard control, AUv3 processing, and
low-latency in-device DSP.

## Status

Phase one ships a working digital mixer core on iPadOS 18: hardware input is
captured through an AVAudioEngine input tap into a preallocated C11-atomic
ring buffer, and the stereo mix bus is rendered by an `AVAudioSourceNode`
driven by the lock-free C mixer. Each console lane performs real per-channel
input routing, gain, pan, mute, solo, and a 4-band parametric EQ inside the
render path, with live peak metering and a master-bus soft limiter. Actual
device timing may differ from the requested 48 kHz setting; the real sample
rate and buffer size are shown in the app header.

## Core features

- Per-channel input routing from any hardware input of the active route
- Channel gain (trim + fader), mute, solo, and pan in the realtime path
- 4-band parametric EQ (low shelf, 2 peaking bands, high shelf) per channel
- Lock-free SPSC ring buffer with click-free parameter ramping
- Live per-channel and master-bus L/R peak metering
- Master-bus soft limiter preventing hard clipping at the converter
- Configurable 32–1024 frame I/O buffer with live session metrics
- 8-slot scene memory (store/recall full console state)
- USB-C and Lightning audio interface routes via AVAudioSession

## Planned (not yet implemented)

- Core MIDI and Network MIDI control
- WebSocket keyboard/control bridge and LAN remote control
- AUv3 insert effects
- Persistent scene storage across app launches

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
