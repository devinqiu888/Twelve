package com.example.twelve

import android.app.Application
import androidx.annotation.StringRes

class TwelveApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        L10n.lookup = { id, args ->
            if (args.isEmpty()) getString(id) else getString(id, *args)
        }
    }
}

internal object L10n {
    lateinit var lookup: (Int, Array<out Any?>) -> String

    fun text(@StringRes id: Int, vararg arguments: Any?): String = lookup(id, arguments)
}
