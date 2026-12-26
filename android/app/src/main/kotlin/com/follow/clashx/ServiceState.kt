package com.follow.clashx

import com.follow.clashx.common.GlobalState
import com.follow.clashx.common.PortalMeasureBridge
import com.follow.clashx.common.PortalOwner
import com.follow.clashx.common.PortalRuntime
import com.follow.clashx.common.PortalRuntimeState
import com.follow.clashx.models.SharedState
import io.flutter.embedding.engine.FlutterEngine
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

object ServiceState {
    private val machine = ServiceStateMachine(AndroidServiceStateHost)
    private val trafficLock = Any()
    private var trafficJob: Job? = null

    init {
        // The notification remains alive while the Activity is paused or absent.
        // Follow the native owner, not the last mode Flutter wrote, so the shade
        // keeps sampling Xray without waking the dashboard's one-second ticker.
        PortalRuntimeState.addObserver { _, next, _ -> followTraffic(next) }
        followTraffic(PortalRuntimeState.current())
    }

    private fun followTraffic(runtime: PortalRuntime) = synchronized(trafficLock) {
        trafficJob?.cancel()
        trafficJob = null
        if (runtime !is PortalRuntime.Active || runtime.owner != PortalOwner.Xray) return@synchronized
        trafficJob = GlobalState.launch {
            while (PortalRuntimeState.current() == runtime) {
                val answer = withContext(Dispatchers.IO) {
                    runCatching { PortalMeasureBridge.traffic?.invoke() }.getOrNull()
                }
                val up = (answer?.get("up") as? Number)?.toLong()
                val down = (answer?.get("down") as? Number)?.toLong()
                if (answer?.get("ok") == true && up != null && down != null &&
                    answer?.get("generation") == runtime.generation &&
                    answer["fdEpoch"] == runtime.fdEpoch) {
                    machine.reportXrayTraffic(runtime.generation, runtime.fdEpoch, up, down)
                }
                delay(3_000L)
            }
        }
    }

    val runState = machine.runState

    val vpnDemandedBySystem = machine.vpnDemandedBySystem

    val isRunRequested: Boolean
        get() = machine.isRunRequested

    fun attachFlutterEngine(engine: FlutterEngine) =
        AndroidServiceStateHost.attachFlutterEngine(engine)

    fun detachFlutterEngine(engine: FlutterEngine) {
        if (AndroidServiceStateHost.detachFlutterEngine(engine)) {
            machine.dropFlutterStart()
            machine.cancelDeferredPing()
        }
    }

    /// Whether the machine already has options in hand.
    val hasSharedState: Boolean get() = machine.hasSharedState

    /// Points the tunnel at the core that is about to carry it.
    fun pointTunnelAt(child: Boolean) = machine.pointTunnelAt(child)

    /// The engine, configured and listening, for a start with no Flutter behind it.
    suspend fun prepareCore(): Boolean = machine.prepareCore()

    suspend fun handleToggleAction() = machine.handleToggleAction()

    suspend fun handleStartAction() = machine.handleStartAction()

    suspend fun handleStopAction() = machine.handleStopAction()

    suspend fun handleVpnRevokeAction() = machine.handleVpnRevokeAction()

    suspend fun handleVpnStartRequested() = machine.handleVpnStartRequested()

    suspend fun awaitRunTime(): Long = machine.awaitRunTime()

    fun requestStart(): Deferred<Boolean> = machine.requestStart()

    fun requestStop(): Deferred<Boolean> = machine.requestStop()

    fun requestRestart(): Deferred<Boolean> = machine.requestRestart()

    fun syncSharedState(state: SharedState) = machine.syncSharedState(state)

    internal fun onNativeEvents(events: List<NativeFreshnessEvent>) = machine.onNativeEvents(events)

    internal fun commitNativeRoute(selectedName: String) = machine.commitNativeRoute(selectedName)

    internal fun resetNativeFreshness() = machine.resetNativeFreshness()

    internal fun onNativeListenerState(active: Boolean) = machine.onNativeListenerState(active)

    /// Surfaces a failed shade Test in the notification (or clears a pending one on success),
    /// writing the measured number back on success so the shade shows a fresh latency.
    /// [deferred] is true when the Test was handed to the app's own sweep: the stale
    /// number is cleared without a failure line, and the app's report lands through
    /// [reportXrayProgress].
    fun reportPingResult(
        ok: Boolean,
        latency: Int? = null,
        recordId: String? = null,
        leaf: String? = null,
        deferred: Boolean = false,
    ) = machine.reportPingResult(ok, latency, recordId, leaf, deferred)

    /// Starts a shade Test if none is in flight; the answer says whether the caller owns it.
    fun beginPing(): Boolean = machine.beginPing()

    fun currentPingToken(): Long = machine.currentPingToken()

    fun finishDeferredPing(token: Long) = machine.finishDeferredPing(token)

    /// A fresh Xray reading from the shared measurement session, written into
    /// the notification while a Test is in flight (progress, not completion).
    fun reportXrayProgress(latency: Int, leaf: String) = machine.reportXrayProgress(latency, leaf)

    internal fun captureRequestToken(): RunRequest = machine.captureRequestToken()

    internal suspend fun handleServiceLost(token: RunRequest) = machine.handleServiceLost(token)
}
