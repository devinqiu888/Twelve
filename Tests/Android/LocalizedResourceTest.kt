package com.example.twelve

import java.io.File
import java.util.Locale
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Before
import org.w3c.dom.Element

/** Local JVM tests run without an Android Context. Read the same strings as the app. */
abstract class LocalizedResourceTest {
    @Before fun useChineseResources() {
        useResources("values", Locale.SIMPLIFIED_CHINESE)
    }

    protected fun useResources(directory: String, locale: Locale) {
        val strings = mutableMapOf<Int, String>()
        val parser = DocumentBuilderFactory.newInstance().newDocumentBuilder()
        val files = requireNotNull(File("src/main/res", directory).listFiles())
        for (file in files.filter { it.extension == "xml" }) {
            val nodes = parser.parse(file).getElementsByTagName("string")
            for (i in 0 until nodes.length) {
                val element = nodes.item(i) as Element
                val id = R.string::class.java.getField(element.getAttribute("name")).getInt(null)
                strings[id] = element.textContent.removeSurrounding("\"").replace("\\n", "\n")
            }
        }
        L10n.lookup = { id, arguments ->
            val format = strings.getValue(id)
            if (arguments.isEmpty()) format else String.format(locale, format, *arguments)
        }
    }
}
