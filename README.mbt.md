# moon_sf2

[![CI](https://github.com/xiguaAp6y3/moon_sf2/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/xiguaAp6y3/moon_sf2/actions/workflows/check.yml)
[![mooncakes.io version](https://img.shields.io/badge/mooncakes.io-0.1.3-blue)](https://mooncakes.io/docs/xiguaAp6y3/moon_sf2)
[Changelog](https://github.com/xiguaAp6y3/moon_sf2/blob/main/CHANGELOG.md)

Pure MoonBit **SoundFont2 (SF2)** wavetable bank parser and **General MIDI** polyphonic software synthesizer with zero C FFI dependencies. Designed for `wasm`, `wasm-gc`, `js`, and `native` targets.

## Project Goal

`moon_sf2` provides a self-contained, memory-safe, zero-FFI audio synthesis pipeline in pure MoonBit—covering RIFF/SF2 binary parsing and authoring, SoundFont2 voice/envelope/filter/modulator DSP, stereo Reverb & Chorus effects, Standard MIDI File (SMF) parsing and sample-accurate sequencing, and 16-bit PCM WAV export.

## Installation

Add the module to your MoonBit project via `mooncakes.io`:

```bash
moon add xiguaAp6y3/moon_sf2
```

Then import the packages you need in your `moon.pkg`:

```text
import {
  "xiguaAp6y3/moon_sf2",
  "xiguaAp6y3/moon_sf2/sf2",
  "xiguaAp6y3/moon_sf2/synth",
  "xiguaAp6y3/moon_sf2/midi",
}
```

## Package Architecture

| Package | Responsibility |
| --- | --- |
| `xiguaAp6y3/moon_sf2` | High-level facade (`parse_sf2`, `parse_midi`, `new_synthesizer`, `render_midi_to_wav`, `encode_wav_pcm16`, `inspect_riff`) |
| `xiguaAp6y3/moon_sf2/riff` | Bounds-checked `ByteReader` and recursive word-aligned `RIFF` / `LIST` container parser |
| `xiguaAp6y3/moon_sf2/sf2` | SoundFont 2.01 & 2.04 parser (`INFO`, `sdta` `smpl`/`sm24`, 9-table `pdta` Hydra), zone inheritance, and `Sf2Builder` |
| `xiguaAp6y3/moon_sf2/synth` | Polyphonic wavetable `Synthesizer`, DAHDSR envelopes, dual LFOs, Biquad low-pass filter, modulators, stereo Reverb/Chorus, WAV encoder |
| `xiguaAp6y3/moon_sf2/midi` | Standard MIDI File (Format 0/1/2) parser, per-sequence `MidiTrack` isolation, sample-accurate `MidiSequencer`, and `MidiBuilder` |
| `xiguaAp6y3/moon_sf2/cmd/main` | Self-contained runnable demo generating an in-memory SF2 bank, C-major MIDI arpeggio, and stereo WAV |

## Features

- **Zero-FFI RIFF / SF2 2.01 & 2.04 Parser** (`xiguaAp6y3/moon_sf2/riff`, `xiguaAp6y3/moon_sf2/sf2`)
  - Bounds-checked `ByteReader` and recursive word-aligned `RIFF` / `LIST` container parser
  - Full `INFO`, `sdta` (`smpl` 16-bit + `sm24` 24-bit PCM extension), and 9-table `pdta` Hydra parser (`phdr`, `pbag`, `pmod`, `pgen`, `inst`, `ibag`, `imod`, `igen`, `shdr`)
  - Global-zone inheritance, key/velocity range intersection, and additive preset/instrument generator resolution per SoundFont 2.01 §9.4
  - Programmatic `Sf2Builder` for generating valid `RIFF sfbk` binaries in pure MoonBit
- **Polyphonic SoundFont2 & General MIDI Synthesizer** (`xiguaAp6y3/moon_sf2/synth`)
  - DAHDSR Volume & Modulation envelopes, dual delayed LFOs (Modulation & Vibrato), resonant 2nd-order Biquad low-pass filter
  - 16 MIDI channels (including Bank/Program selection, percussion Channel 9 bank 128, CC#1/7/10/11/64/91/93/120/121/123, 14-bit Pitch Bend, RPN Pitch Bend Sensitivity)
  - Continuous & until-release sample looping with linear and cubic Catmull-Rom interpolation, polyphony voice stealing, and exclusive class cutoff
  - Built-in Stereo Schroeder/Freeverb Reverb and modulated delay-line Chorus
- **Standard MIDI File (SMF) Parser & Sample-Accurate Sequencer** (`xiguaAp6y3/moon_sf2/midi`)
  - Format 0 (single track), Format 1 (parallel synchronous tracks stably merged on a shared tempo map), and Format 2 (independent time-isolated sequences stored in `tracks` without cross-merging, queried via `sequence_count`, `sequence_events`, and `sequence_duration`)
  - VLQ delta-times, Running Status, Tempo meta events, SysEx/Meta handling, and `MidiBuilder` (`build`, `build_format1`, `build_format2`)
  - Strictly sample-accurate `MidiSequencer` with cumulative tempo-anchored tick-to-sample scheduling, sub-block event splitting (zero chunk-size dependence and zero clock drift), loop wrapping, and per-sequence selection (`sequence_index` / `select_sequence`)
  - Built-in 16-bit PCM RIFF/WAV encoder (`render_midi_to_wav(..., sequence_index=...)`)

## Usage & Runnable Example

### 1. Build an SF2 + MIDI In-Memory and Render WAV

The snippet below is an executable `mbt check` test verified by `moon test`:

```mbt check
///|
test "build minimal sf2 and synthesize" {
  let sb = @sf2.Sf2Builder::new(bank_name="QuickStart")
  let pcm = [0, 16000, 28000, 16000, 0, -16000, -28000, -16000]
  let smp = sb.add_sample("Wave", pcm, 44100, 69, loop_start=0, loop_end=8)
  let inst = sb.add_instrument("Inst", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("Preset", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  let mb = @midi.MidiBuilder::new(resolution=480)
  mb.add_note(0, 120, 0, 69, 100)
  let wav = @moon_sf2.render_midi_to_wav(
    sb.build(),
    mb.build(),
    sample_rate=22050,
    tail_seconds=0.05,
  )
  inspect(wav.length() > 44, content="true")
}
```

### 2. Format-2 Multi-Sequence MIDI Parsing & Isolated Rendering

```mbt check
///|
test "format 2 independent sequences" {
  let sb = @sf2.Sf2Builder::new(bank_name="Fmt2Demo")
  let pcm = [0, 16000, 28000, 16000, 0, -16000, -28000, -16000]
  let smp = sb.add_sample("Wave", pcm, 44100, 69, loop_start=0, loop_end=8)
  let inst = sb.add_instrument("Inst", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("Preset", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])

  let seq0 = @midi.MidiBuilder::new(resolution=480)
  seq0.add_tempo(0, 60)
  seq0.add_note(0, 240, 0, 60, 100)

  let seq1 = @midi.MidiBuilder::new(resolution=480)
  seq1.add_tempo(0, 180)
  seq1.add_note(0, 240, 0, 72, 100)

  let midi_bytes = @midi.MidiBuilder::build_format2(
    [seq0, seq1],
    resolution=480,
  )
  let mf = @moon_sf2.parse_midi(midi_bytes)
  inspect(mf.sequence_count(), content="2")
  inspect((mf.sequence_duration(0) - 0.5).abs() < 1.0e-5, content="true")
  let wav1 = @moon_sf2.render_midi_to_wav(
    sb.build(),
    midi_bytes,
    sample_rate=22050,
    tail_seconds=0.05,
    sequence_index=1,
  )
  inspect(wav1.length() > 44, content="true")
}
```

### 3. Real-Time Note Triggering & Streaming Render

```moonbit no-check
let sf = @moon_sf2.parse_sf2(sf2_bytes)
let syn = @moon_sf2.new_synthesizer(sf, sample_rate=44100)
syn.note_on(0, 60, 100)

let frames = 2048
let left = FixedArray::make(frames, 0.0)
let right = FixedArray::make(frames, 0.0)
syn.render(left, right, frames)
syn.note_off(0, 60)

let wav_bytes = @moon_sf2.encode_wav_pcm16(left, right, frames, 44100)
```

## Reproducible Build, Test & Run

Requires a MoonBit toolchain with `moonc >= 1.0.0-rc3` (check with `moon version --all`):

```bash
moon update
moon check --deny-warn --target all
moon build --deny-warn --target all
moon test --deny-warn --target all
moon run cmd/main
moon fmt --check
moon info
```

Running the built-in CLI demo (`moon run cmd/main`) prints:

```text
moon_sf2 demo rendered successfully!
SF2 bytes: 784
MIDI bytes: 72
WAV bytes: 273464 (container=RIFF)
```

### Test coverage

Run the instrumented suite separately from the four-target tests:

```bash
moon coverage clean
moon coverage analyze -- -f summary
```

On 2026-12-30, MoonBit RC3 reported **1,883 / 2,206 (85.36%)** on the default Wasm target for revision [95004d6](https://github.com/xiguaAp6y3/moon_sf2/commit/95004d6). This includes the demo entry point (0/38), which CI runs separately. The summary counts compiler coverage points, not test cases.

## External Baseline Differential Verification

### Three-track GM regression (2026-12-30)

```bash
moon test moon_sf2_test.mbt --target all --deny-warn --filter "*differential*"
```

This command checks frozen reference ranges without installing a second engine. For the independent comparison below, we passed the same in-memory SF2 and Format 1 MIDI bytes generated by that test to MeltySynth 2.4.1 and moon_sf2 (95004d6, Wasm). Each engine rendered 66,150 stereo frames at 44,100 Hz from the start, without looping. Dry disables reverb and chorus. Wet enables both.

| Metric | moon_sf2 | MeltySynth 2.4.1 |
| --- | ---: | ---: |
| Dry left RMS | 0.051288 | 0.047402 |
| Dry right RMS | 0.068030 | 0.065240 |
| Dry peak across channels | 0.305850 | 0.294358 |
| Dry left zero crossings | 920 | 904 |
| Dry stereo energy | 480.148402 | 430.184758 |
| Wet stereo energy | 594.060399 | 485.325953 |

Energy is the sum of squared samples across both channels. Dry energy was 11.61% higher in moon_sf2. Effects increased energy by 23.72% in moon_sf2 and 12.82% in MeltySynth. The regression checks dry RMS, peak and crossing ranges and a positive wet energy increase. It does not enforce exact waveform or energy agreement.

### Historical public fixture comparison

The following five-second measurements predate 0.1.3. They were not remeasured in the December 30 regression.

Waveforms and resolved SF2 region parameters were cross-checked against `sinshu/MeltySynth` (`2.4.1`, upstream reference for `sinshu/rustysynth`):

- **Public fixture (`schellingb/TinySoundFont` `florestan-subset.sf2` + `venture.mid`, 5.0 s @ 44.1 kHz, 220,500 frames)**:
  - All 17 presets, 17 instruments, 55 sample headers, key/velocity ranges, loop bounds, and root keys resolved identically.
  - Rendered stereo RMS: `moon_sf2` `0.033768` / `0.033772` vs `MeltySynth` `0.034192` / `0.034195` (`1.24%` difference); peak `0.177641` vs `0.166544`; energy `502.9256` vs `515.6052` (`2.46%` difference); left zero-crossings `13789` vs `13439`.

## Reference & Attribution

The synthesizer architecture, SF2 generator/envelope/modulator semantics, and stereo effect design are inspired by:
- [sinshu/rustysynth](https://github.com/sinshu/rustysynth) (MIT License)
- [schellingb/TinySoundFont](https://github.com/schellingb/TinySoundFont) (MIT License)

See [NOTICE](NOTICE) for third-party attributions and [LICENSE](LICENSE) for the full Apache-2.0 License.
