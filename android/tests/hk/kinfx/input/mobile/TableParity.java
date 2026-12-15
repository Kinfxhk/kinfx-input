package hk.kinfx.input.mobile;

import java.io.*;
import java.nio.file.*;
import java.util.*;

/** Exercise the shipped asset, not just the small synthetic unit fixture. */
public final class TableParity {
    public static void main(String[] args) throws IOException {
        Path table = Paths.get(args[0]);
        QuickDictionary dict;
        try (InputStream in = Files.newInputStream(table)) {
            dict = QuickDictionary.load(in);
        }
        Map<String, Set<String>> expected = new LinkedHashMap<>();
        boolean rows = false;
        for (String line : Files.readAllLines(table)) {
            if (!rows) {
                rows = line.equals("...");
                continue;
            }
            String[] fields = line.split("\t");
            if (fields.length >= 2 && !line.startsWith("#")) {
                expected.computeIfAbsent(fields[1], k -> new LinkedHashSet<>()).add(fields[0]);
            }
        }
        if (expected.isEmpty() || expected.size() != dict.codeCount()) throw new AssertionError("code count");
        expected.forEach((code, glyphs) -> {
            if (!new ArrayList<>(glyphs).equals(dict.lookup(code))) throw new AssertionError(code);
        });
        System.out.println("Table parity: " + expected.size() + " codes; " + dict.entryCount() + " entries");
    }
}
