package com.follow.clashx

import android.app.Activity
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.view.Surface
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import kotlin.math.abs
import kotlin.math.sign

/** Only relative pitch and roll leave this object. No sensor runs without a visible listener. */
internal class SpaceTilt(private val owner: Activity) :
    EventChannel.StreamHandler, SensorEventListener {
    private val sensors by lazy { owner.getSystemService(Activity.SENSOR_SERVICE) as SensorManager }
    private var channel: EventChannel? = null
    private var output: EventChannel.EventSink? = null
    private var resumed = false
    private var registered = false
    private var orientation = -1
    private val base = FloatArray(9)
    private val matrix = FloatArray(9)
    private var last = 0L

    fun attach(messenger: BinaryMessenger) {
        close()
        channel = EventChannel(messenger, "io.portal.xfc/space_tilt").also { it.setStreamHandler(this) }
    }
    fun close() {
        onCancel(null)
        channel?.setStreamHandler(null)
        channel = null
    }
    fun resume() { resumed = true; start() }
    fun pause() { resumed = false; stop() }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        output = events
        start()
    }
    override fun onCancel(arguments: Any?) { output = null; stop() }
    private fun start() {
        if (!resumed || registered || output == null) return
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_GAME_ROTATION_VECTOR)
            ?: sensors.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR) ?: return
        registered = sensors.registerListener(this, sensor, 33333)
    }
    private fun stop() {
        if (registered) sensors.unregisterListener(this)
        registered = false
        last = 0L
        orientation = -1
    }
    private fun response(v: Float): Double =
        (v.sign * ((abs(v) - .022f) / .285f).coerceIn(0f, 1f)).toDouble()

    @Suppress("DEPRECATION")
    override fun onSensorChanged(event: SensorEvent) {
        if (!registered || !resumed || event.timestamp - last < 30000000L) return
        last = event.timestamp
        val rotation = owner.windowManager.defaultDisplay.rotation
        SensorManager.getRotationMatrixFromVector(matrix, event.values)
        if (orientation != rotation) {
            orientation = rotation
            matrix.copyInto(base)
        }
        // Current screen normal projected into the initial device basis.
        fun axis(i: Int) = base[i]*matrix[2]+base[i+3]*matrix[5]+base[i+6]*matrix[8]
        val x = response(axis(0))
        val y = response(axis(1))
        output?.success(when (rotation) {
            Surface.ROTATION_90 -> listOf(y, x)
            Surface.ROTATION_180 -> listOf(-x, y)
            Surface.ROTATION_270 -> listOf(-y, -x)
            else -> listOf(x, -y)
        })
    }
    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
