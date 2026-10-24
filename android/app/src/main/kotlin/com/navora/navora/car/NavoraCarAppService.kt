package com.navora.navora.car

import androidx.car.app.CarAppService
import androidx.car.app.Session
import androidx.car.app.validation.HostValidator

/**
 * Entry point for Android Auto (projection).
 * Declared in AndroidManifest with the NAVIGATION category + automotive_app_desc.xml.
 *
 * Host validation (W0-2): no longer ALLOW_ALL. Debug builds (DHU/sideload
 * testing) keep the debug override; every other build allows only the known
 * Play car-host allowlist shipped by the Car App Library. See [CarHostPolicy].
 */
class NavoraCarAppService : CarAppService() {
  override fun createHostValidator(): HostValidator {
    return when (CarHostPolicy.modeFor(applicationInfo.flags)) {
      CarHostPolicy.Mode.ALLOW_ALL -> {
        // Debug only: DHU + locally signed test hosts must be able to attach.
        HostValidator.ALLOW_ALL_HOSTS_VALIDATOR
      }
      CarHostPolicy.Mode.ALLOWLIST -> {
        HostValidator.Builder(applicationContext)
          .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
          .build()
      }
    }
  }

  override fun onCreateSession(): Session = NavoraSession()
}
