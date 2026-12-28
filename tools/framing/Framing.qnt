module Framing {
  pure val lf = 10
  pure val alphabet = Set(120, 13, lf) // x, CR, LF
  type Bytes = List[int]
  type Outcome = { frames: List[Bytes], error: int, residual: List[Bytes] }
  pure val initial: Outcome = { frames: [], error: 0, residual: [] }

  // Split the entire word at every LF before applying any byte limit.
  pure def reference(input: Bytes, cap: int): Outcome = {
    val split = input.foldl({ records: [], last: [] }, (parts, b) =>
      if (b == lf) { records: parts.records.append(parts.last), last: [] }
      else parts.with("last", parts.last.append(b)))
    val prefix = split.records.foldl(initial, (out, record) =>
      if (out.error != 0) out
      else if (record.length() > cap) out.with("error", cap)
      else out.with("frames", out.frames.append(record)))
    if (split.last.length() > cap) prefix.with("error", cap)
    else if (prefix.error != 0 or split.last == []) prefix
    else prefix.with("residual", [split.last])
  }

  type State = {
    phase: str, cap: int, chunks: List[Bytes], cursor: int, suffix: Bytes,
    pending: Bytes, remaining: int, result: Outcome, stepOK: bool,
  }
  var s: State

  pure def start(cap: int, chunks: List[Bytes]): State = {
    phase: "read", cap: cap, chunks: chunks, cursor: 0, suffix: [],
    pending: [], remaining: cap, result: initial, stepOK: true,
  }
  action init = {
    nondet cap = Set(1, 2, 3).oneOf()
    s' = start(cap, []).with("phase", "build")
  }

  // Choose every cut, with at most one empty chunk at any position.
  val input = s.chunks.foldl([], (word, piece) => word.concat(piece))
  action addByte = {
    nondet b = alphabet.oneOf()
    val i = s.chunks.length() - 1
    all {
      input.length() < 4,
      any {
        s' = s.with("chunks", s.chunks.append([b])),
        all {
          i >= 0, s.chunks[i] != [],
          s' = s.with("chunks", s.chunks.replaceAt(i, s.chunks[i].append(b))),
        },
      },
    }
  }
  action build = all {
    s.phase == "build",
    any {
      addByte,
      all {
        s.chunks.indices().forall(i => s.chunks[i] != []),
        s' = s.with("chunks", s.chunks.append([])),
      },
      s' = s.with("phase", "read"),
    },
  }

  // Look one byte beyond the budget for LF. The fault removes that lookahead.
  pure def frameNext(st: State, chunk: Bytes, faulty: bool): State = {
    val width = st.remaining + (if (faulty) 0 else 1)
    val positions = chunk.indices().filter(i => i < width and chunk[i] == lf)
    val end = positions.fold(chunk.length(), (a, b) => if (a < b) a else b)
    if (chunk == []) st
    else if (end < chunk.length()) {
      val record = st.pending.concat(chunk.slice(0, end))
      val rest = chunk.slice(end + 1, chunk.length())
      val out = st.result.with("frames", st.result.frames.append(record))
      st.with("result", out).with("suffix", rest).with("pending", []).with("remaining", st.cap)
    } else if (chunk.length() > st.remaining)
      st.with("phase", "error").with("result", st.result.with("error", st.cap))
    else st.with("pending", st.pending.concat(chunk)).with("remaining", st.remaining - chunk.length())
  }

  // Relate one call to the original bytes, independently of its LF search.
  pure def validCall(before: State, chunk: Bytes, after: State): bool = {
    val bytes = before.pending.concat(chunk)
    val n = before.result.frames.length()
    val frames = after.result.frames
    if (after.phase == "error") and {
      frames == before.result.frames, bytes.length() > before.cap,
      0.to(before.cap).forall(i => bytes[i] != lf),
    }
    else if (frames.length() == n) and {
      frames == before.result.frames, after.pending == bytes, after.suffix == [],
      bytes.indices().forall(i => bytes[i] != lf),
    }
    else and {
      frames.length() == n + 1, frames[n].length() <= before.cap,
      frames == before.result.frames.append(frames[n]),
      frames[n].indices().forall(i => frames[n][i] != lf),
      frames[n].append(lf).concat(after.suffix) == bytes,
      after.pending == [], after.remaining == before.cap,
    }
  }

  action consume(faulty: bool): bool = all {
    s.phase == "read",
    s.suffix != [] or s.cursor < s.chunks.length(),
    {
      val drain = s.suffix != []
      val chunk = if (drain) s.suffix else s.chunks[s.cursor]
      val ready = if (drain) s.with("suffix", []) else s.with("cursor", s.cursor + 1)
      val updated = frameNext(ready, chunk, faulty)
      s' = updated.with("stepOK", validCall(ready, chunk, updated))
    },
  }

  action eof = all {
    s.phase == "read", s.cursor == s.chunks.length(), s.suffix == [],
    s' = s.with("phase", "eof").with("result",
      s.result.with("residual", if (s.remaining == s.cap) [] else [s.pending])),
  }
  val finished = s.phase == "eof" or s.phase == "error"
  action stop = all { finished, s' = s }
  action step = any { build, consume(false), eof, stop }

  val oneFrame = s.stepOK
  val budget = s.remaining >= 0 and s.remaining + s.pending.length() == s.cap
  val wholeInput = not(finished) or s.result == reference(input, s.cap)

  // Replay the same partition through the correct and faulty readers.
  action example = all { s.phase == "build", s' = start(s.cap, [[120], [], [lf, lf, 13]]) }
  action exampleStep = any { example, consume(false), eof, stop }
  action faultyStep = any { example, consume(true), eof, stop }
  val noExample = s.cap != 1 or s.phase != "eof"
}
