package hk.kinfx.input.mobile;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.Reader;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;

public final class QuickDictionary {
    private static final QuickDictionary EMPTY =
            new QuickDictionary(Collections.<String, List<String>>emptyMap(), 0);

    private final Map<String, List<String>> entries;
    private final int totalEntries;

    private QuickDictionary(Map<String, List<String>> entries, int totalEntries) {
        this.entries = entries;
        this.totalEntries = totalEntries;
    }

    public static QuickDictionary empty() {
        return EMPTY;
    }

    public static QuickDictionary load(InputStream in) throws IOException {
        if (in == null) {
            return EMPTY;
        }
        return load(new InputStreamReader(in, StandardCharsets.UTF_8));
    }

    public static QuickDictionary load(Reader reader) throws IOException {
        if (reader == null) {
            return EMPTY;
        }
        BufferedReader br =
                (reader instanceof BufferedReader)
                        ? (BufferedReader) reader
                        : new BufferedReader(reader);
        Map<String, LinkedHashSet<String>> builder = new HashMap<String, LinkedHashSet<String>>();
        boolean inBody = false;
        boolean firstLine = true;
        String line;
        while ((line = br.readLine()) != null) {
            if (firstLine) {
                firstLine = false;
                if (!line.isEmpty() && line.charAt(0) == '\uFEFF') {
                    line = line.substring(1);
                }
            }
            if (!inBody) {
                if ("...".equals(line.trim())) {
                    inBody = true;
                }
                continue;
            }
            if (line.isEmpty()) {
                continue;
            }
            String trimmed = line.trim();
            if (trimmed.isEmpty() || trimmed.charAt(0) == '#') {
                continue;
            }
            int firstTab = line.indexOf('\t');
            if (firstTab <= 0) {
                continue;
            }
            String text = line.substring(0, firstTab).trim();
            if (text.isEmpty()) {
                continue;
            }
            int secondTab = line.indexOf('\t', firstTab + 1);
            String rawCode =
                    (secondTab >= 0)
                            ? line.substring(firstTab + 1, secondTab)
                            : line.substring(firstTab + 1);
            String code = rawCode.trim().toLowerCase(Locale.ROOT);
            if (code.isEmpty()) {
                continue;
            }
            LinkedHashSet<String> list = builder.get(code);
            if (list == null) {
                list = new LinkedHashSet<String>();
                builder.put(code, list);
            }
            list.add(text);
        }

        if (builder.isEmpty()) {
            return EMPTY;
        }
        Map<String, List<String>> frozen = new HashMap<String, List<String>>(builder.size() * 2);
        int count = 0;
        for (Map.Entry<String, LinkedHashSet<String>> entry : builder.entrySet()) {
            List<String> candidates =
                    Collections.unmodifiableList(new ArrayList<String>(entry.getValue()));
            frozen.put(entry.getKey(), candidates);
            count += candidates.size();
        }
        return new QuickDictionary(frozen, count);
    }

    public List<String> lookup(String code) {
        if (code == null || code.isEmpty()) {
            return Collections.emptyList();
        }
        List<String> result = entries.get(code);
        if (result == null) {
            String lower = code.toLowerCase(Locale.ROOT);
            if (!lower.equals(code)) {
                result = entries.get(lower);
            }
        }
        return result != null ? result : Collections.<String>emptyList();
    }

    public int codeCount() {
        return entries.size();
    }

    public int entryCount() {
        return totalEntries;
    }
}
