package com.lecto.lecto

import io.flutter.embedding.engine.FlutterEngine

/**
 * Lets a recording outlive the screen it was started from.
 *
 * Everything Lecto does, recording included, runs inside one Flutter engine,
 * and Flutter normally ends that engine together with its activity. So pressing
 * Back on Home, or clearing Lecto from the list of recent apps, was enough to
 * end a lecture that was still being recorded.
 *
 * While a recording is running the engine is kept instead, and handed to the
 * next activity that opens. Only ever touched from the main thread.
 */
internal object EngineKeeper {

    /** Whether a lecture is being recorded, paused or not. */
    var recording = false

    private var kept: FlutterEngine? = null

    fun keep(engine: FlutterEngine) {
        kept = engine
    }

    /** The engine that was kept, if there is one. Only the first caller gets it. */
    fun take(): FlutterEngine? = kept.also { kept = null }
}
