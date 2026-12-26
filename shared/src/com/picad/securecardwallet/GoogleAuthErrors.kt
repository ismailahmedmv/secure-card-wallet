package com.picad.securecardwallet

/**
 * Turns Google Play services status codes into messages a person can act on.
 * Kept free of Android types so it can be unit-tested on the JVM.
 * Codes: com.google.android.gms.common.api.CommonStatusCodes and GoogleSignInStatusCodes.
 */
object GoogleAuthErrors {
    const val SIGN_IN_REQUIRED = 4
    const val NETWORK_ERROR = 7
    const val INTERNAL_ERROR = 8
    const val DEVELOPER_ERROR = 10
    const val ERROR = 13
    const val INTERRUPTED = 14
    const val TIMEOUT = 15
    const val CANCELED = 16
    const val API_NOT_CONNECTED = 17
    const val SIGN_IN_FAILED = 12500
    const val SIGN_IN_CANCELLED = 12501
    const val SIGN_IN_CURRENTLY_IN_PROGRESS = 12502

    const val CANCELLED_MESSAGE = "Google sign-in was cancelled."

    fun isCancel(statusCode: Int) = statusCode == CANCELED || statusCode == SIGN_IN_CANCELLED

    fun message(statusCode: Int?): String = when (statusCode) {
        CANCELED, SIGN_IN_CANCELLED -> CANCELLED_MESSAGE
        NETWORK_ERROR, TIMEOUT, INTERRUPTED -> "Couldn't reach Google. Check your internet and try again."
        DEVELOPER_ERROR -> "Google sign-in isn't set up for this copy of the app (code 10). Install the app from Google Play, or continue with email."
        API_NOT_CONNECTED -> "Google Play services isn't available on this device. Update it, or continue with email."
        SIGN_IN_REQUIRED -> "Choose a Google account to continue."
        SIGN_IN_CURRENTLY_IN_PROGRESS -> "Google sign-in is already open. Finish it, then try again."
        INTERNAL_ERROR, ERROR, SIGN_IN_FAILED -> "Google sign-in failed (code $statusCode). Try again in a moment."
        null -> "Google sign-in failed. Try again, or continue with email."
        else -> "Google sign-in failed (code $statusCode)."
    }
}
