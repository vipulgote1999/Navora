package com.navora.navora.car

/**
 * Host-validator policy for the Android Auto car host.
 *
 * Google Play review expects the app to trust only known car hosts: the
 * production validator must allowlist host certificate signatures + package
 * names instead of accepting every host. `HostValidator.ALLOW_ALL_HOSTS_VALIDATOR`
 * is only correct for the Desktop Head Unit and sideloaded testing, so it is
 * gated behind the debug build flag ([modeFor]).
 *
 * The F-Droid / sideload distribution consequence is documented in
 * docs/ANDROID_AUTO.md §7: a non-Play build is not surfaced by the car host
 * launcher, so the production allowlist applies to the Play build only.
 *
 * Kept free of Android imports so the whole policy is unit-testable on the
 * JVM; [NavoraCarAppService.createHostValidator] wires it to the real
 * androidx.car.app HostValidator.
 */
object CarHostPolicy {
  /** `ApplicationInfo.FLAG_DEBUGGABLE` (pinned: this file has no Android imports). */
  const val FLAG_DEBUGGABLE = 0x00000002

  /** Which validator the car app service must build. */
  enum class Mode { ALLOW_ALL, ALLOWLIST }

  /** Debug override for DHU/sideload runs; production always allowlists. */
  fun modeFor(applicationFlags: Int): Mode =
    if (applicationFlags and FLAG_DEBUGGABLE != 0) Mode.ALLOW_ALL else Mode.ALLOWLIST

  /** One allowlist entry: `<sha256 signature>, <package name>`. */
  data class HostIdentity(val signature: String, val packageName: String) {
    companion object {
      /** Parses one `signature, package` resource entry; null when malformed. */
      fun parse(raw: String?): HostIdentity? {
        if (raw == null) return null
        val comma = raw.indexOf(',')
        if (comma < 0) return null
        val signature = raw.substring(0, comma).trim()
        val packageName = raw.substring(comma + 1).trim()
        if (signature.isEmpty() || packageName.isEmpty()) return null
        return HostIdentity(signature, packageName)
      }
    }
  }

  /** Parses the `hosts_allowlist` string-array entries into identities. */
  fun parseAllowlist(rawEntries: List<String>): List<HostIdentity> =
    rawEntries.mapNotNull { HostIdentity.parse(it) }

  /**
   * Mirrors androidx.car.app HostValidator allowlist semantics: a production
   * build allows a host only when BOTH its certificate signature and package
   * name match an allowlisted identity. A signature-less host is rejected
   * (that is exactly what an unsigned/impostor host presents), and so is a
   * known signature presented under the wrong package.
   */
  fun isHostAllowed(
    debugBuild: Boolean,
    hostSignature: String?,
    hostPackage: String?,
    allowlist: List<HostIdentity>,
  ): Boolean {
    if (debugBuild) return true
    val signature = hostSignature?.trim().orEmpty()
    val packageName = hostPackage?.trim().orEmpty()
    if (signature.isEmpty() || packageName.isEmpty()) return false
    return allowlist.any { identity ->
      identity.signature.equals(signature, ignoreCase = true) &&
        identity.packageName == packageName
    }
  }
}
