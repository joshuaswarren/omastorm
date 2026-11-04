import Quickshell
import Quickshell.Io

// The bar side of the export check (tests/integration/export.sh): a second
// client on one state.json with no map of its own, like the bar process.
// The check writes the trigger file once the window has panned; the bar
// then takes a new sweep — a live volume arriving — and the session writes
// the on-screen view over what is on disk. The camera on disk is the
// window's, and must survive the bar's write.
ShellRoot {
    id: root
    property var session: PluginSession
    readonly property string trigger: Quickshell.env("OMASTORM_SWEEP_TRIGGER") || ""
    readonly property string scan: Quickshell.env("OMASTORM_SWEEP_SCAN") || ""
    IpcHandler {
        target: "locationTest"
        function ready(): bool {
            return root.session.initialized && root.session.hasView
                && !root.session.remembered.writer.running;
        }
    }
    Process {
        id: waiter
        command: ["sh", "-c", "while [ ! -f \"$1\" ]; do sleep 0.1; done", "omastorm-sweep", root.trigger]
        running: root.trigger !== ""
        onExited: root.sweep()
    }
    // A new frame on screen, the way a live volume arrives: the newest of
    // a live timeline, so the export names it as the live head. The
    // archive fixture is not a live source, so no volume can reach a
    // client in the check; the frame is the sweep the bar takes.
    function sweep() {
        var engine = session.engine;
        if (!engine.state || !root.scan) return;
        var state = JSON.parse(JSON.stringify(engine.state));
        state.mode = "live";
        state.frame = state.frame || {};
        state.frame.id = "sweep-" + root.scan;
        state.frame.scanTime = root.scan;
        state.timeline = [{id: state.frame.id, scanTime: root.scan, startMs: 0}];
        engine.state = state;
    }
}
