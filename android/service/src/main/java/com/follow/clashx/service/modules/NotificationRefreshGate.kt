package com.follow.clashx.service.modules

import com.follow.clashx.service.models.NotificationParams

/** Coalesces display-only latency changes without delaying service status or actions. */
internal class NotificationRefreshGate(
    initial: NotificationParams,
    private var interactive: Boolean,
) {
    private var latest = initial
    private var posted = initial

    fun onParams(params: NotificationParams): NotificationParams? {
        latest = params
        val display = if (interactive || params.startedAtMillis != posted.startedAtMillis ||
            params.server != posted.server || params.filter != posted.filter
        ) {
            params
        } else {
            // Preserve the last visible result while applying all other status/action fields.
            params.copy(latency = posted.latency, pingError = posted.pingError)
        }
        if (display == posted) return null
        posted = display
        return display
    }

    fun onScreenChanged(isInteractive: Boolean, current: NotificationParams = latest): NotificationParams? {
        interactive = isInteractive
        return onParams(current)
    }

    // Keep the existing unlock repost for ROMs that drop keyguard notification updates.
    fun onUnlock(current: NotificationParams = latest): NotificationParams {
        latest = current
        posted = current
        return current
    }
}
