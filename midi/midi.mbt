///|
/// Errors raised while parsing Standard MIDI Files (`.mid`).
#derive(Debug, Eq)
pub(all) suberror MidiError {
  Riff(err~ : @riff.RiffError)
  InvalidHeader(expected~ : String, actual~ : String)
  UnsupportedDivision(raw~ : Int32)
  InvalidRunningStatus(offset~ : Int32)
  InvalidVlq(offset~ : Int32)
  TrackOutOfBounds(offset~ : Int32, needed~ : Int32, available~ : Int32)
}

///|
pub impl Show for MidiError with fn output(self, logger) {
  match self {
    Riff(err~) => logger.write_string("MIDI read error: \{err}")
    InvalidHeader(expected~, actual~) =>
      logger.write_string(
        "Invalid MIDI header: expected '\{expected}', got '\{actual}'",
      )
    UnsupportedDivision(raw~) =>
      logger.write_string("Unsupported SMPTE MIDI time division: \{raw}")
    InvalidRunningStatus(offset~) =>
      logger.write_string("Invalid MIDI running status at offset \{offset}")
    InvalidVlq(offset~) =>
      logger.write_string(
        "Invalid variable-length quantity at offset \{offset}",
      )
    TrackOutOfBounds(offset~, needed~, available~) =>
      logger.write_string(
        "MIDI track exceeds declared length at \{offset}: needed \{needed} bytes, available \{available}",
      )
  }
}

///|
pub extend MidiError with Show::{output, to_string}

///|
pub extend MidiError with Eq::{equal, not_equal}

///|
pub extend MidiError with @debug.Debug::{to_repr}

///|
/// Decoded MIDI event positioned at an absolute tick.
#derive(Debug, Eq)
pub(all) enum MidiMessageKind {
  ChannelEvent(
    channel~ : Int32,
    command~ : Int32,
    data1~ : Int32,
    data2~ : Int32,
  )
  Tempo(microseconds_per_quarter~ : Int32)
  EndOfTrack
  Meta(meta_type~ : Int32)
  SysEx
  SystemCommon(status~ : Int32)
}

///|
pub extend MidiMessageKind with Eq::{equal, not_equal}

///|
pub extend MidiMessageKind with @debug.Debug::{to_repr}

///|
/// Timed MIDI event (`tick` in PPQN units).
#derive(Debug, Eq)
pub(all) struct TimedMidiEvent {
  tick : Int32
  kind : MidiMessageKind
}

///|
pub extend TimedMidiEvent with Eq::{equal, not_equal}

///|
pub extend TimedMidiEvent with @debug.Debug::{to_repr}

///|
/// A single parsed MIDI track (`MTrk`) or independent Format-2 sequence.
#derive(Debug, Eq)
pub(all) struct MidiTrack {
  events : Array[TimedMidiEvent]
  duration_seconds : Double
}

///|
pub extend MidiTrack with Eq::{equal, not_equal}

///|
pub extend MidiTrack with @debug.Debug::{to_repr}

///|
/// Parsed Standard MIDI File.
///
/// - Format 0: single track (`tracks[0]`), reflected in `events` and `duration_seconds`.
/// - Format 1: parallel synchronous tracks (`tracks`) merged stably into `events` with shared tempo `duration_seconds`.
/// - Format 2: independent sequences (`tracks`), never cross-merged; `events` and `duration_seconds` mirror sequence 0,
///   while all sequences are accessible via `sequence_count`, `sequence_events`, and `sequence_duration`.
pub struct MidiFile {
  format : Int32
  track_count : Int32
  resolution : Int32
  tracks : Array[MidiTrack]
  events : Array[TimedMidiEvent]
  duration_seconds : Double
}

///|
/// Number of playable sequences in this MIDI file (`tracks.length()` for Format 2, `1` for non-empty Format 0/1).
pub fn MidiFile::sequence_count(self : MidiFile) -> Int32 {
  if self.format == 2 {
    self.tracks.length()
  } else if self.tracks.is_empty() && self.events.is_empty() {
    0
  } else {
    1
  }
}

///|
/// Return the events for sequence `index` (independent track for Format 2; merged timeline at `index == 0` for Format 0/1).
pub fn MidiFile::sequence_events(
  self : MidiFile,
  index : Int32,
) -> Array[TimedMidiEvent] {
  if self.format == 2 {
    if index >= 0 && index < self.tracks.length() {
      self.tracks[index].events
    } else {
      []
    }
  } else if index == 0 {
    self.events
  } else {
    []
  }
}

///|
/// Return the duration in seconds for sequence `index`.
pub fn MidiFile::sequence_duration(self : MidiFile, index : Int32) -> Double {
  if self.format == 2 {
    if index >= 0 && index < self.tracks.length() {
      self.tracks[index].duration_seconds
    } else {
      0.0
    }
  } else if index == 0 {
    self.duration_seconds
  } else {
    0.0
  }
}

///|
fn ensure_track_bytes(
  r : @riff.ByteReader,
  end_pos : Int32,
  needed : Int32,
) -> Unit raise MidiError {
  let available = end_pos - r.position()
  if needed < 0 || needed > available {
    raise TrackOutOfBounds(
      offset=r.position(),
      needed~,
      available=if available < 0 { 0 } else { available },
    )
  }
}

///|
fn read_track_u8(
  r : @riff.ByteReader,
  end_pos : Int32,
) -> Int32 raise MidiError {
  ensure_track_bytes(r, end_pos, 1)
  r.read_u8() catch {
    err => raise Riff(err~)
  }
}

///|
fn read_vlq(r : @riff.ByteReader, end_pos : Int32) -> Int32 raise MidiError {
  let mut val = 0
  for i in 0..<4 {
    let b = read_track_u8(r, end_pos)
    val = (val << 7) | (b & 0x7F)
    if (b & 0x80) == 0 {
      return val
    }
    if i == 3 {
      raise InvalidVlq(offset=r.position())
    }
  }
  val
}

///|
fn parse_track(
  data : Bytes,
  offset : Int32,
  length : Int32,
) -> Array[TimedMidiEvent] raise MidiError {
  let r = @riff.ByteReader::at(data, offset)
  let end_pos = offset + length
  let out : Array[TimedMidiEvent] = []
  let mut tick = 0
  let mut running_status = -1
  while r.position() < end_pos {
    let delta = read_vlq(r, end_pos)
    tick += delta
    let first = read_track_u8(r, end_pos)
    let status = if (first & 0x80) != 0 {
      if first < 0xF0 {
        running_status = first
      }
      first
    } else {
      if running_status < 0 {
        raise InvalidRunningStatus(offset=r.position() - 1)
      }
      // Put back data1 by stepping cursor back 1 byte.
      r.seek(r.position() - 1) catch {
        err => raise Riff(err~)
      }
      running_status
    }
    if status == 0xFF {
      running_status = -1
      let meta_type = read_track_u8(r, end_pos)
      let len = read_vlq(r, end_pos)
      if meta_type == 0x51 && len == 3 {
        let b0 = read_track_u8(r, end_pos)
        let b1 = read_track_u8(r, end_pos)
        let b2 = read_track_u8(r, end_pos)
        let us = (b0 << 16) | (b1 << 8) | b2
        out.push({ tick, kind: Tempo(microseconds_per_quarter=us), })
      } else {
        ensure_track_bytes(r, end_pos, len)
        r.skip(len) catch {
          err => raise Riff(err~)
        }
        if meta_type == 0x2F {
          out.push({ tick, kind: EndOfTrack, })
          break
        } else {
          out.push({ tick, kind: Meta(meta_type~), })
        }
      }
    } else if status == 0xF0 || status == 0xF7 {
      running_status = -1
      let len = read_vlq(r, end_pos)
      ensure_track_bytes(r, end_pos, len)
      r.skip(len) catch {
        err => raise Riff(err~)
      }
      out.push({ tick, kind: SysEx, })
    } else if status >= 0xF0 {
      running_status = -1
      let data_len = match status {
        0xF1 | 0xF3 => 1
        0xF2 => 2
        _ => 0
      }
      for _ in 0..<data_len {
        ignore(read_track_u8(r, end_pos))
      }
      out.push({ tick, kind: SystemCommon(status~), })
    } else {
      let cmd = status & 0xF0
      let ch = status & 0x0F
      let d1 = read_track_u8(r, end_pos)
      let d2 = if cmd == 0xC0 || cmd == 0xD0 {
        0
      } else {
        read_track_u8(r, end_pos)
      }
      out.push({
        tick,
        kind: ChannelEvent(channel=ch, command=cmd, data1=d1, data2=d2),
      })
    }
  }
  out
}

///|
fn compute_duration_seconds(
  events : Array[TimedMidiEvent],
  resolution : Int32,
) -> Double {
  let mut us_per_quarter = 500000 // default 120 BPM
  let mut last_tick = 0
  let mut elapsed = 0.0
  for ev in events {
    let dt = ev.tick - last_tick
    if dt > 0 {
      elapsed += dt.to_double() *
        (us_per_quarter.to_double() / 1_000_000.0) /
        resolution.to_double()
      last_tick = ev.tick
    }
    match ev.kind {
      Tempo(microseconds_per_quarter~) =>
        if microseconds_per_quarter > 0 {
          us_per_quarter = microseconds_per_quarter
        }
      _ => ()
    }
  }
  elapsed
}

///|
fn event_sort_priority(kind : MidiMessageKind) -> Int32 {
  match kind {
    Tempo(_) => 0
    Meta(_) | SysEx | SystemCommon(_) => 1
    ChannelEvent(command~, ..) => {
      let cmd = command & 0xF0
      if cmd == 0xB0 || cmd == 0xC0 || cmd == 0xD0 || cmd == 0xE0 {
        2
      } else {
        3
      }
    }
    EndOfTrack => 4
  }
}

///|
fn merge_tracks_stably(tracks : Array[MidiTrack]) -> Array[TimedMidiEvent] {
  let tagged : Array[(TimedMidiEvent, Int32, Int32, Int32)] = []
  for track_idx, trk in tracks {
    for ev_idx, ev in trk.events {
      tagged.push((ev, event_sort_priority(ev.kind), track_idx, ev_idx))
    }
  }
  tagged.sort_by((a, b) => {
    let tc = a.0.tick.compare(b.0.tick)
    if tc != 0 {
      return tc
    }
    let pc = a.1.compare(b.1)
    if pc != 0 {
      return pc
    }
    let trc = a.2.compare(b.2)
    if trc != 0 {
      return trc
    }
    a.3.compare(b.3)
  })
  tagged.map(item => item.0)
}

///|
/// Parse a Standard MIDI File (`MThd` + `MTrk` chunks) from bytes.
pub fn parse_midi(data : Bytes) -> MidiFile raise MidiError {
  let r = @riff.ByteReader::new(data)
  let magic = r.read_fourcc() catch { err => raise Riff(err~) }
  if magic != "MThd" {
    raise InvalidHeader(expected="MThd", actual=magic)
  }
  let hdr_len_raw = r.read_u32_be() catch { err => raise Riff(err~) }
  let hdr_len = hdr_len_raw.reinterpret_as_int()
  let format = r.read_u16_be() catch { err => raise Riff(err~) }
  let track_count = r.read_u16_be() catch { err => raise Riff(err~) }
  let division = r.read_u16_be() catch { err => raise Riff(err~) }
  if hdr_len < 6 {
    raise InvalidHeader(expected="MThd length >= 6", actual=hdr_len.to_string())
  }
  if format > 2 {
    raise InvalidHeader(
      expected="SMF format 0, 1, or 2",
      actual=format.to_string(),
    )
  }
  if (format == 0 && track_count != 1) ||
    ((format == 1 || format == 2) && track_count < 1) {
    raise InvalidHeader(
      expected="valid track count for SMF format",
      actual=track_count.to_string(),
    )
  }
  if (division & 0x8000) != 0 || division <= 0 {
    raise UnsupportedDivision(raw=division)
  }
  let extra = hdr_len - 6
  if extra > 0 {
    r.skip(extra) catch {
      err => raise Riff(err~)
    }
  }
  let tracks : Array[MidiTrack] = []
  for _ in 0..<track_count {
    let trk_magic = r.read_fourcc() catch { err => raise Riff(err~) }
    if trk_magic != "MTrk" {
      raise InvalidHeader(expected="MTrk", actual=trk_magic)
    }
    let trk_len_raw = r.read_u32_be() catch { err => raise Riff(err~) }
    let trk_len = trk_len_raw.reinterpret_as_int()
    let trk_start = r.position()
    if trk_len < 0 || trk_len > data.length() - trk_start {
      raise Riff(
        err=@riff.RiffError::InvalidChunkSize(
          id="MTrk",
          size=trk_len,
          remaining=data.length() - trk_start,
        ),
      )
    }
    let trk_events = parse_track(data, trk_start, trk_len)
    let trk_duration = compute_duration_seconds(trk_events, division)
    tracks.push({ events: trk_events, duration_seconds: trk_duration, })
    r.seek(trk_start + trk_len) catch {
      err => raise Riff(err~)
    }
  }
  let (events, duration_seconds) = if format == 2 {
    if tracks.is_empty() {
      ([], 0.0)
    } else {
      (tracks[0].events, tracks[0].duration_seconds)
    }
  } else if tracks.is_empty() {
    ([], 0.0)
  } else if tracks.length() == 1 {
    (tracks[0].events, tracks[0].duration_seconds)
  } else {
    let merged = merge_tracks_stably(tracks)
    (merged, compute_duration_seconds(merged, division))
  }
  {
    format,
    track_count,
    resolution: division,
    tracks,
    events,
    duration_seconds,
  }
}

///|
/// Sample-accurate MIDI sequencer driving a `@synth.Synthesizer`.
pub struct MidiSequencer {
  synthesizer : @synth.Synthesizer
  midi : MidiFile
  mut sequence_index : Int32
  mut loop_playback : Bool
  mut event_index : Int32
  mut current_sample : Int64
  mut next_event_sample : Int64
  mut current_time_sec : Double
  mut next_event_time_sec : Double
  mut last_event_time_sec : Double
  mut loop_origin_time_sec : Double
  mut us_per_quarter : Int32
  mut last_event_tick : Int32
}

///|
pub fn MidiSequencer::new(
  synthesizer : @synth.Synthesizer,
  midi : MidiFile,
  loop_playback~ : Bool = false,
  sequence_index~ : Int32 = 0,
) -> MidiSequencer {
  let seq = {
    synthesizer,
    midi,
    sequence_index,
    loop_playback,
    event_index: 0,
    current_sample: 0L,
    next_event_sample: 0L,
    current_time_sec: 0.0,
    next_event_time_sec: 0.0,
    last_event_time_sec: 0.0,
    loop_origin_time_sec: 0.0,
    us_per_quarter: 500000,
    last_event_tick: 0,
  }
  seq.schedule_next_event()
  seq
}

///|
fn MidiSequencer::active_events(self : MidiSequencer) -> Array[TimedMidiEvent] {
  self.midi.sequence_events(self.sequence_index)
}

///|
/// Return the number of playable sequences in the attached MIDI file.
pub fn MidiSequencer::sequence_count(self : MidiSequencer) -> Int32 {
  self.midi.sequence_count()
}

///|
/// Switch playback to sequence `index` (resets synthesizer state and rewinds to sample 0).
pub fn MidiSequencer::select_sequence(
  self : MidiSequencer,
  index : Int32,
) -> Unit {
  self.synthesizer.reset()
  self.sequence_index = index
  self.event_index = 0
  self.current_sample = 0L
  self.next_event_sample = 0L
  self.current_time_sec = 0.0
  self.next_event_time_sec = 0.0
  self.last_event_time_sec = 0.0
  self.loop_origin_time_sec = 0.0
  self.us_per_quarter = 500000
  self.last_event_tick = 0
  self.schedule_next_event()
}

///|
pub fn MidiSequencer::set_loop(
  self : MidiSequencer,
  loop_playback : Bool,
) -> Unit {
  self.loop_playback = loop_playback
}

///|
pub fn MidiSequencer::is_finished(self : MidiSequencer) -> Bool {
  !self.loop_playback &&
  self.event_index >= self.active_events().length() &&
  self.synthesizer.active_voice_count() == 0
}

///|
fn MidiSequencer::tick_delta_seconds(
  self : MidiSequencer,
  dt_ticks : Int32,
) -> Double {
  if dt_ticks > 0 && self.midi.resolution > 0 {
    dt_ticks.to_double() *
    (self.us_per_quarter.to_double() / 1_000_000.0) /
    self.midi.resolution.to_double()
  } else {
    0.0
  }
}

///|
fn MidiSequencer::schedule_next_event(self : MidiSequencer) -> Unit {
  let events = self.active_events()
  if self.event_index >= events.length() {
    self.next_event_time_sec = 1.0e18
    self.next_event_sample = 9223372036854775807L
    return
  }
  let ev = events[self.event_index]
  let dt_sec = self.tick_delta_seconds(ev.tick - self.last_event_tick)
  let abs_time = self.loop_origin_time_sec + self.last_event_time_sec + dt_sec
  let sr = self.synthesizer.sample_rate().to_double()
  self.next_event_time_sec = abs_time
  self.next_event_sample = (abs_time * sr).round().to_int64()
}

///|
fn MidiSequencer::restart_loop(
  self : MidiSequencer,
  snap_to_cursor : Bool,
) -> Unit {
  let seq_dur = self.midi.sequence_duration(self.sequence_index)
  if seq_dur <= 0.0 {
    self.schedule_next_event()
    return
  }
  let sr = self.synthesizer.sample_rate().to_double()
  self.synthesizer.note_off_all(immediate=false)
  self.event_index = 0
  self.last_event_tick = 0
  self.last_event_time_sec = 0.0
  self.us_per_quarter = 500000
  if snap_to_cursor {
    self.loop_origin_time_sec = self.current_sample.to_double() / sr
  } else {
    let next_origin = self.loop_origin_time_sec + seq_dur
    self.loop_origin_time_sec = if (next_origin * sr).round().to_int64() <
      self.current_sample {
      self.current_sample.to_double() / sr
    } else {
      next_origin
    }
  }
  self.schedule_next_event()
}

///|
fn MidiSequencer::dispatch_due_events(self : MidiSequencer) -> Unit {
  let events = self.active_events()
  if events.is_empty() {
    return
  }
  let mut wrapped = false
  if self.event_index >= events.length() && self.loop_playback {
    let seq_dur = self.midi.sequence_duration(self.sequence_index)
    if seq_dur > 0.0 {
      self.restart_loop(true)
      wrapped = true
    }
  }
  while self.event_index < events.length() &&
        self.next_event_sample <= self.current_sample {
    let ev = events[self.event_index]
    self.last_event_time_sec += self.tick_delta_seconds(
      ev.tick - self.last_event_tick,
    )
    self.last_event_tick = ev.tick
    match ev.kind {
      ChannelEvent(channel~, command~, data1~, data2~) =>
        self.synthesizer.process_midi_message(channel, command, data1, data2)
      Tempo(microseconds_per_quarter~) =>
        if microseconds_per_quarter > 0 {
          self.us_per_quarter = microseconds_per_quarter
        }
      _ => ()
    }
    self.event_index += 1
    if self.event_index >= events.length() && self.loop_playback && !wrapped {
      let seq_dur = self.midi.sequence_duration(self.sequence_index)
      if seq_dur > 0.0 {
        self.restart_loop(false)
        wrapped = true
      } else {
        self.schedule_next_event()
      }
    } else {
      self.schedule_next_event()
    }
  }
}

///|
/// Render `frame_count` stereo samples, dispatching MIDI events at exact sample boundaries.
pub fn MidiSequencer::render(
  self : MidiSequencer,
  left : FixedArray[Double],
  right : FixedArray[Double],
  frame_count : Int32,
) -> Unit {
  if frame_count <= 0 {
    return
  }
  let sr = self.synthesizer.sample_rate().to_double()
  let max_step = 64
  let tmp_l = FixedArray::make(max_step, 0.0)
  let tmp_r = FixedArray::make(max_step, 0.0)
  let mut wrote = 0
  let event_len = self.active_events().length()
  while wrote < frame_count {
    self.dispatch_due_events()
    let remain = frame_count - wrote
    let mut chunk = if remain < max_step { remain } else { max_step }
    if self.event_index < event_len &&
      self.next_event_sample > self.current_sample {
      let until_next = self.next_event_sample - self.current_sample
      let max_chunk64 = chunk.to_int64()
      if until_next < max_chunk64 {
        let clamped = until_next.to_int()
        if clamped >= 1 {
          chunk = clamped
        }
      }
    }
    self.synthesizer.render(tmp_l, tmp_r, chunk)
    for i in 0..<chunk {
      left[wrote + i] = tmp_l[i]
      right[wrote + i] = tmp_r[i]
    }
    wrote += chunk
    self.current_sample += chunk.to_int64()
    self.current_time_sec = self.current_sample.to_double() / sr
  }
}

///|
/// Programmatic builder for generating Format-0/1 Standard MIDI File bytes.
pub struct MidiBuilder {
  resolution : Int32
  events : Array[TimedMidiEvent]
}

///|
pub fn MidiBuilder::new(resolution~ : Int32 = 480) -> MidiBuilder {
  { resolution, events: [], }
}

///|
pub fn MidiBuilder::add_tempo(
  self : MidiBuilder,
  tick : Int32,
  bpm : Int32,
) -> Unit {
  let us = 60_000_000 / (if bpm > 0 { bpm } else { 120 })
  self.events.push({ tick, kind: Tempo(microseconds_per_quarter=us), })
}

///|
pub fn MidiBuilder::add_program_change(
  self : MidiBuilder,
  tick : Int32,
  channel : Int32,
  program : Int32,
) -> Unit {
  self.events.push({
    tick,
    kind: ChannelEvent(channel~, command=0xC0, data1=program, data2=0),
  })
}

///|
pub fn MidiBuilder::add_control_change(
  self : MidiBuilder,
  tick : Int32,
  channel : Int32,
  controller : Int32,
  value : Int32,
) -> Unit {
  self.events.push({
    tick,
    kind: ChannelEvent(channel~, command=0xB0, data1=controller, data2=value),
  })
}

///|
pub fn MidiBuilder::add_pitch_bend(
  self : MidiBuilder,
  tick : Int32,
  channel : Int32,
  value_14bit : Int32,
) -> Unit {
  let clamped = if value_14bit < 0 {
    0
  } else if value_14bit > 16383 {
    16383
  } else {
    value_14bit
  }
  self.events.push({
    tick,
    kind: ChannelEvent(
      channel~,
      command=0xE0,
      data1=clamped & 0x7F,
      data2=(clamped >> 7) & 0x7F,
    ),
  })
}

///|
pub fn MidiBuilder::add_note(
  self : MidiBuilder,
  tick : Int32,
  duration_ticks : Int32,
  channel : Int32,
  key : Int32,
  velocity : Int32,
) -> Unit {
  self.events.push({
    tick,
    kind: ChannelEvent(channel~, command=0x90, data1=key, data2=velocity),
  })
  self.events.push({
    tick: tick + duration_ticks,
    kind: ChannelEvent(channel~, command=0x80, data1=key, data2=0),
  })
}

///|
fn write_vlq(buf : @buffer.Buffer, value : Int32) -> Unit {
  let v = if value < 0 { 0 } else { value }
  if v < 0x80 {
    buf.write_byte(v.to_byte())
  } else if v < 0x4000 {
    buf.write_byte((((v >> 7) & 0x7F) | 0x80).to_byte())
    buf.write_byte((v & 0x7F).to_byte())
  } else if v < 0x20_0000 {
    buf.write_byte((((v >> 14) & 0x7F) | 0x80).to_byte())
    buf.write_byte((((v >> 7) & 0x7F) | 0x80).to_byte())
    buf.write_byte((v & 0x7F).to_byte())
  } else {
    buf.write_byte((((v >> 21) & 0x7F) | 0x80).to_byte())
    buf.write_byte((((v >> 14) & 0x7F) | 0x80).to_byte())
    buf.write_byte((((v >> 7) & 0x7F) | 0x80).to_byte())
    buf.write_byte((v & 0x7F).to_byte())
  }
}

///|
/// Encode a single MIDI track's events into an `MTrk` payload (with trailing End-of-Track).
fn encode_smf_track(events : Array[TimedMidiEvent]) -> Bytes {
  let tagged : Array[(TimedMidiEvent, Int32, Int32)] = []
  for idx, ev in events {
    tagged.push((ev, event_sort_priority(ev.kind), idx))
  }
  tagged.sort_by((a, b) => {
    let tc = a.0.tick.compare(b.0.tick)
    if tc != 0 {
      return tc
    }
    let pc = a.1.compare(b.1)
    if pc != 0 {
      return pc
    }
    a.2.compare(b.2)
  })
  let trk = @buffer.Buffer()
  let mut last_tick = 0
  for item in tagged {
    let ev = item.0
    match ev.kind {
      ChannelEvent(channel~, command~, data1~, data2~) => {
        let dt = ev.tick - last_tick
        last_tick = ev.tick
        write_vlq(trk, dt)
        let status = (command & 0xF0) | (channel & 0x0F)
        trk.write_byte(status.to_byte())
        trk.write_byte((data1 & 0x7F).to_byte())
        if (command & 0xF0) != 0xC0 && (command & 0xF0) != 0xD0 {
          trk.write_byte((data2 & 0x7F).to_byte())
        }
      }
      Tempo(microseconds_per_quarter~) => {
        let dt = ev.tick - last_tick
        last_tick = ev.tick
        write_vlq(trk, dt)
        trk.write_byte(b'\xFF')
        trk.write_byte(b'\x51')
        trk.write_byte(b'\x03')
        trk.write_byte(((microseconds_per_quarter >> 16) & 0xFF).to_byte())
        trk.write_byte(((microseconds_per_quarter >> 8) & 0xFF).to_byte())
        trk.write_byte((microseconds_per_quarter & 0xFF).to_byte())
      }
      _ => ()
    }
  }
  write_vlq(trk, 0)
  trk.write_byte(b'\xFF')
  trk.write_byte(b'\x2F')
  trk.write_byte(b'\x00')
  trk.to_bytes()
}

///|
/// Assemble an SMF binary (`MThd` + N `MTrk` chunks) for `format` 0, 1, or 2.
fn build_smf_bytes(
  format : Int32,
  resolution : Int32,
  tracks : Array[Array[TimedMidiEvent]],
) -> Bytes {
  let encoded_tracks = tracks.map(encode_smf_track)
  let mut total_trk_bytes = 0
  for trk_bytes in encoded_tracks {
    total_trk_bytes += 8 + trk_bytes.length()
  }
  let out = @buffer.Buffer(capacity=14 + total_trk_bytes)
  out.write_string_utf8("MThd")
  out.write_uint_be(6U)
  out.write_uint16_be(format.reinterpret_as_uint().to_uint16())
  out.write_uint16_be(encoded_tracks.length().reinterpret_as_uint().to_uint16())
  out.write_uint16_be(resolution.reinterpret_as_uint().to_uint16())
  for trk_bytes in encoded_tracks {
    out.write_string_utf8("MTrk")
    out.write_uint_be(trk_bytes.length().reinterpret_as_uint())
    out.write_bytesview(trk_bytes)
  }
  out.to_bytes()
}

///|
/// Serialize recorded MIDI events into a single-track Format-0 SMF binary `Bytes`.
pub fn MidiBuilder::build(self : MidiBuilder) -> Bytes {
  build_smf_bytes(0, self.resolution, [self.events])
}

///|
/// Serialize multiple parallel synchronous tracks into a Format-1 SMF binary `Bytes`.
pub fn MidiBuilder::build_format1(
  tracks : Array[MidiBuilder],
  resolution? : Int32,
) -> Bytes {
  let res = match resolution {
    Some(r) => r
    None => if tracks.is_empty() { 480 } else { tracks[0].resolution }
  }
  build_smf_bytes(1, res, tracks.map(b => b.events))
}

///|
/// Serialize multiple independent sequences into a Format-2 SMF binary `Bytes`.
pub fn MidiBuilder::build_format2(
  sequences : Array[MidiBuilder],
  resolution? : Int32,
) -> Bytes {
  let res = match resolution {
    Some(r) => r
    None => if sequences.is_empty() { 480 } else { sequences[0].resolution }
  }
  build_smf_bytes(2, res, sequences.map(b => b.events))
}
