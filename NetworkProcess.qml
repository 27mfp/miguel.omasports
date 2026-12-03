import QtQuick
import Quickshell.Io

// Shared argv-based process wrapper for provider requests. It converts the
// streamed Process lifecycle into one output signal and one failure
// signal, preventing stale or duplicate callbacks when a process is stopped.
SecureProcess {
  id: root

  property bool handled: false
  property bool started: false
  property int processGeneration: 0
  property int serial: 0
  property var pendingChunks: []
  property bool hasNonWhitespace: false
  property bool outputReady: false
  property int maxOutputBytes: 4 * 1024 * 1024
  property int timeoutMs: 20000
  property int outputBytes: 0
  property bool discardOutput: false

  signal output(string text)
  signal failed()

  function resetOutputBuffer() {
    root.pendingChunks = []
    root.hasNonWhitespace = false
    root.outputReady = false
  }

  property Timer watchdog: Timer {
    interval: root.timeoutMs
    repeat: false
    onTriggered: {
      if (!root.running) return
      root.discardOutput = true
      root.hardStop()
    }
  }

  property Timer completionTimer: Timer {
    // Leave a short grace window for the stdout parser to publish its final
    // buffer after QProcess reports that it stopped.
    interval: 50
    repeat: false
    property int expectedGeneration: -1

    onTriggered: {
      if (expectedGeneration !== root.processGeneration || root.handled || root.running) return
      if (root.outputReady && root.hasNonWhitespace) {
        var payload = root.pendingChunks.join("")
        root.resetOutputBuffer()
        // Emit before marking handled so existing resolvers can atomically gate
        // and update their per-request state in the callback.
        root.output(payload)
        root.handled = true
        return
      }
      root.resetOutputBuffer()
      root.failed()
      root.handled = true
    }
  }

  stdout: SplitParser {
    // Empty split marker exposes bounded chunks from the underlying pipe. This
    // avoids an unbounded whole-response buffer.
    splitMarker: ""
    onRead: function(data) {
      if (root.handled || root.discardOutput) return
      var chunk = String(data || "")
      if (chunk.length === 0) return
      // UTF-16 length is a conservative upper bound for the UTF-8 payloads the
      // providers return; the producer enforces the exact byte ceiling too.
      var nextBytes = root.outputBytes + chunk.length * 2
      if (nextBytes > root.maxOutputBytes * 2) {
        root.discardOutput = true
        root.resetOutputBuffer()
        root.hardStop()
        return
      }
      root.outputBytes = nextBytes
      root.pendingChunks.push(chunk)
      if (!root.hasNonWhitespace && /\S/.test(chunk)) root.hasNonWhitespace = true
      root.outputReady = true
    }
  }

  onRunningChanged: {
    if (root.running) {
      root.completionTimer.stop()
      root.resetOutputBuffer()
      root.outputBytes = 0
      root.discardOutput = false
      root.started = true
      root.processGeneration++
      root.watchdog.restart()
      return
    }
    root.watchdog.stop()
    if (!root.started) return
    root.started = false
    if (root.discardOutput) {
      root.resetOutputBuffer()
    }
    // stdout may close just before or just after Process.running changes
    // depending on the provider and Qt event ordering. Defer completion one
    // turn so a complete stdout payload always wins over empty-output fallback.
    root.completionTimer.expectedGeneration = root.processGeneration
    root.completionTimer.restart()
  }
}
