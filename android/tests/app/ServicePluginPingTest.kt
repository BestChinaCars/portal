package com.follow.clashx

import com.follow.clashx.plugins.ServicePlugin
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private class RecordingMessenger(
    private val onSend: (() -> Unit)? = null,
) : BinaryMessenger {
    val sent = mutableListOf<String>()

    override fun send(channel: String, message: ByteBuffer?) {
        onSend?.invoke()
        sent += channel
    }

    override fun send(channel: String, message: ByteBuffer?, callback: BinaryMessenger.BinaryReply?) {
        onSend?.invoke()
        sent += channel
    }

    override fun setMessageHandler(channel: String, handler: BinaryMessenger.BinaryMessageHandler?) {
    }

    override fun makeBackgroundTaskQueue(): BinaryMessenger.TaskQueue? = null

    override fun makeBackgroundTaskQueue(
        options: BinaryMessenger.TaskQueueOptions?,
    ): BinaryMessenger.TaskQueue? = null
}

/**
 * The shade's Test button prefers the app's own sweep (`notifyPingRequested`) and falls back to
 * the native sweep when no engine is attached. The fallback decision is only truthful if the
 * companion channel is dropped when the engine detaches, so that is what these tests pin.
 */
class ServicePluginPingTest {
    private val messenger = RecordingMessenger()

    @After
    fun reset() {
        ServicePlugin.appChannel = null
        ServicePlugin.mainThreadPoster = null
    }

    private fun binding(): FlutterPlugin.FlutterPluginBinding {
        val constructor = FlutterPlugin.FlutterPluginBinding::class.java.constructors
            .first { it.parameterCount == 7 }
        return constructor.newInstance(
            null,
            null,
            messenger,
            null,
            null,
            null,
            null,
        ) as FlutterPlugin.FlutterPluginBinding
    }

    @Test
    fun `the app channel is dropped when the engine detaches`() {
        val plugin = ServicePlugin()
        plugin.onAttachedToEngine(binding())

        assertNotNull("attach must publish the live channel", ServicePlugin.appChannel)

        plugin.onDetachedFromEngine(binding())

        assertNull("detach must drop the stale channel", ServicePlugin.appChannel)
    }

    @Test
    fun `the shade ping is refused while no engine is attached`() {
        ServicePlugin.appChannel = null

        assertFalse(ServicePlugin.notifyPingRequested())
    }

    @Test
    fun `the deferred handoff clears stale latency before Flutter can answer`() {
        var handoff = false
        var posted: Runnable? = null
        ServicePlugin.appChannel = MethodChannel(RecordingMessenger(), ServicePlugin.SERVICE_CHANNEL)
        ServicePlugin.mainThreadPoster = { runnable ->
            assertTrue("handoff must precede dispatch", handoff)
            posted = runnable
        }
        assertTrue(ServicePlugin.notifyPingRequested(7L) { handoff = true })
        assertTrue(handoff)
        assertNotNull(posted)
    }

    @Test
    fun `the shade ping posts the channel call to the main thread and delivers it there`() {
        // The receiver's handlePingAction is a suspend worker: the request must hop to the
        // main thread before the channel call, exactly like the neighboring ping events.
        var posted: Runnable? = null
        var deliveredOn: Thread? = null
        val messenger = RecordingMessenger { deliveredOn = Thread.currentThread() }
        ServicePlugin.appChannel = MethodChannel(messenger, ServicePlugin.SERVICE_CHANNEL)
        ServicePlugin.mainThreadPoster = { runnable -> posted = runnable }

        val worker = Thread { ServicePlugin.notifyPingRequested() }
        worker.start()
        worker.join()

        assertNotNull("the call must be posted, never invoked on the worker thread", posted)
        assertNull("nothing may reach the channel before the main-thread hop runs", deliveredOn)

        val main = Thread { posted!!.run() }
        main.start()
        main.join()

        assertEquals("the posted call must be delivered on the hopping thread", main, deliveredOn)
        assertEquals(ServicePlugin.SERVICE_CHANNEL, messenger.sent.single())
    }
}
