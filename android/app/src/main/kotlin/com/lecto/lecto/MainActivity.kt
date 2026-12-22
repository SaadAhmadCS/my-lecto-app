package com.lecto.lecto

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    /** Pick up a recording that went on while no screen of Lecto was open. */
    override fun provideFlutterEngine(context: Context): FlutterEngine? = EngineKeeper.take()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        LectoChannel.attach(flutterEngine, applicationContext)
    }

    // Called just before Flutter decides whether to end the engine, below.
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
        if (EngineKeeper.recording) EngineKeeper.keep(flutterEngine)
    }

    /**
     * Pressing Back on Home and clearing Lecto from the recent apps both end up
     * here, and neither is somebody asking for the lecture to stop.
     */
    override fun shouldDestroyEngineWithHost(): Boolean = !EngineKeeper.recording
}
