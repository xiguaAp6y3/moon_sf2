# Changelog

## 0.1.3 (2026-12-29)

- Reject RIFF chunks that exceed their parent container and MIDI tracks with invalid lengths.
- Validate SoundFont table sentinels, sample header bounds and the length of the optional 24-bit sample data.
- Fix SF2 zone generator merging, range intersections and modulator overrides.
- Release sustained voices when CC 121 resets controllers and normalize invalid synthesizer settings.
- Add regression tests for malformed banks, zone merging and controller resets. Keep CI sensitive to public interface changes while allowing generated header comments to vary across toolchains.

## 0.1.2 (2026-12-21)

- Keep SMF Format 2 tracks independent, with separate tempo maps, durations and playback selection.
- Remove render lookahead so notes start on the requested sample even after a partial block.
- Test sample timing and waveform consistency across block sizes and render slices with effects enabled and disabled.
