package com.example.twelve

import android.content.Context
import android.graphics.Typeface
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.widget.EditText
import android.util.TypedValue
import android.view.inputmethod.EditorInfo
import android.graphics.Canvas
import android.graphics.Paint
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView

internal object ShortInviteCode {
    const val length = 5
    private const val alphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
    private fun whitespace(char: Char) = char == ' ' || char in '\u0009'..'\u000D'

    fun normalize(value: String): String? {
        val trimmed = value.trim(::whitespace)
        if (trimmed.length > length) return null
        val code = trimmed.map { if (it in 'a'..'z') it - ('a' - 'A') else it }.joinToString("")
        return code.takeIf { it.all { char -> char in alphabet } }
    }

    fun selectionOffset(value: String, offset: Int, length: Int): Int =
        (offset - value.indexOfFirst { !whitespace(it) }.coerceAtLeast(0)).coerceIn(0, length)
}

@Composable
internal fun InviteCodeField(
    value: String,
    onChange: (String) -> Unit,
    label: String,
    enabled: Boolean,
    onSubmit: () -> Unit
) {
    val currentChange by rememberUpdatedState(onChange)
    val currentSubmit by rememberUpdatedState(onSubmit)
    val colors = MaterialTheme.colorScheme
    val textSize = MaterialTheme.typography.titleLarge.fontSize.value
    Surface(
        shape = MaterialTheme.shapes.medium,
        modifier = Modifier.widthIn(max = 280.dp),
        color = colors.background
    ) {
        AndroidView(
            factory = { context ->
                InviteCodeEditor(context).apply {
                    edit = { currentChange(it) }
                    setOnEditorActionListener { _, action, _ ->
                        if (action != EditorInfo.IME_ACTION_DONE) return@setOnEditorActionListener false
                        currentSubmit()
                        true
                    }
                }
            },
            modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp),
            update = { editor ->
                editor.hint = label
                editor.panel = colors.surfaceContainerLow.toArgb()
                editor.outline = colors.outline.toArgb()
                editor.active = colors.primary.toArgb()
                editor.isEnabled = enabled
                editor.setTextColor(colors.onSurface.toArgb())
                editor.setHintTextColor(android.graphics.Color.TRANSPARENT)
                editor.setTextSize(TypedValue.COMPLEX_UNIT_SP, textSize)
                editor.updateSpacing()
                if (editor.text.toString() != value) editor.replaceCode(value, value.length, value.length)
            }
        )
    }
}

private class InviteCodeEditor(context: Context) : EditText(context), TextWatcher {
    var edit: (String) -> Unit = {}
    private var changing = false
    private var previous = ""
    private var previousStart = 0
    private var previousEnd = 0

    var panel = 0
    var outline = 0
    var active = 0
    private val slotPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val density get() = resources.displayMetrics.density

    fun updateSpacing() {
        if (width == 0) return
        val stride = width / ShortInviteCode.length.toFloat()
        val glyph = paint.measureText("W")
        val spacing = ((stride - glyph) / textSize).coerceAtLeast(0f)
        if (letterSpacing != spacing) letterSpacing = spacing
        val inset = ((stride - glyph) / 2).toInt().coerceAtLeast(0)
        if (paddingLeft != inset) setPadding(inset, paddingTop, 0, paddingBottom)
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        updateSpacing()
    }

    override fun onDraw(canvas: Canvas) {
        val stride = width / ShortInviteCode.length.toFloat()
        canvas.save()
        canvas.translate(scrollX.toFloat(), scrollY.toFloat())
        for (index in 0 until ShortInviteCode.length) {
            val selected = hasFocus() && index == selectionStart.coerceIn(0, ShortInviteCode.length - 1)
            val left = index * stride + 3 * density
            val right = (index + 1) * stride - 3 * density
            slotPaint.style = Paint.Style.FILL
            slotPaint.color = panel
            canvas.drawRoundRect(left, density, right, height - density, 12 * density, 12 * density, slotPaint)
            slotPaint.style = Paint.Style.STROKE
            slotPaint.strokeWidth = if (selected) 2 * density else density
            slotPaint.color = if (selected) active else outline
            canvas.drawRoundRect(left, density, right, height - density, 12 * density, 12 * density, slotPaint)
        }
        canvas.restore()
        super.onDraw(canvas)
    }

    init {
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD or
            InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        setSingleLine(true)
        typeface = Typeface.MONOSPACE
        gravity = Gravity.CENTER_VERTICAL or Gravity.START
        layoutDirection = LAYOUT_DIRECTION_LTR
        setBackgroundColor(android.graphics.Color.TRANSPARENT)
        val horizontal = (16 * resources.displayMetrics.density).toInt()
        val vertical = (12 * resources.displayMetrics.density).toInt()
        setPadding(horizontal, vertical, horizontal, vertical)
        imeOptions = EditorInfo.IME_ACTION_DONE or EditorInfo.IME_FLAG_FORCE_ASCII or EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        importantForAutofill = IMPORTANT_FOR_AUTOFILL_NO
        addTextChangedListener(this)
    }

    override fun beforeTextChanged(value: CharSequence, start: Int, count: Int, after: Int) {
        if (changing) return
        previous = value.toString()
        previousStart = selectionStart.coerceIn(0, value.length)
        previousEnd = selectionEnd.coerceIn(0, value.length)
    }

    override fun onTextChanged(value: CharSequence, start: Int, before: Int, count: Int) = Unit

    override fun afterTextChanged(value: Editable) {
        if (changing) return
        val raw = value.toString()
        val normalized = ShortInviteCode.normalize(raw)
        if (normalized == null) {
            replaceCode(previous, previousStart, previousEnd)
            return
        }
        if (normalized != raw) {
            replaceCode(normalized,
                ShortInviteCode.selectionOffset(raw, selectionStart, normalized.length),
                ShortInviteCode.selectionOffset(raw, selectionEnd, normalized.length))
        }
        edit(normalized)
    }

    fun replaceCode(value: String, start: Int, end: Int) {
        changing = true
        try {
            text?.let { it.replace(0, it.length, value) }
            setSelection(start, end)
        } finally {
            changing = false
        }
    }
}
