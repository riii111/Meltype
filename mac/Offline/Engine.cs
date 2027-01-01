// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Runtime.InteropServices;
using System.Text;
using Meltype.Engine.Conversion;
using Meltype.Engine.Detection;
using Meltype.Engine.Lexicon;
using Meltype.Engine.Romaji;

[JsonSerializable(typeof(List<string[]>))]
internal partial class CandidateJson : JsonSerializerContext { }

internal static class Engine
{
    private static Func<LanguageDetector>? create;
    private static LanguageLexicon lexicon = null!;
    private static KanaKanjiConverter converter = null!;

    [UnmanagedCallersOnly(EntryPoint = "offline_open")]
    public static int Open(IntPtr path)
    {
        try
        {
            var root = Marshal.PtrToStringUTF8(path)!;
            var dictionary = SystemDictionary.Load(Path.Combine(root, "meltype.dic"));
            var romaji = new RomajiConverter(RomajiTable.CreateStandard());
            lexicon = LanguageLexicon.Load(dictionary, romaji, root);
            converter = new KanaKanjiConverter(dictionary);
            // LanguageDetector caches the previous input. Never share it across calls.
            create = () => new LanguageDetector(lexicon, romaji, converter);
            return 1;
        }
        catch { return 0; }
    }

    [UnmanagedCallersOnly(EntryPoint = "offline_read")]
    public static IntPtr Read(IntPtr input)
    {
        try
        {
            var raw = Marshal.PtrToStringUTF8(input)!;
            var output = new StringBuilder();
            int offset = 0;
            foreach (var w in create!().ReadWords(raw).Words)
            {
                if (w.Start != offset || w.End <= offset) return IntPtr.Zero;
                output.Append(w.Kind == SpanKind.Japanese && w.Surface.Length > 0 ? w.Surface : raw[w.Start..w.End]);
                offset = w.End;
            }
            return offset == raw.Length ? Marshal.StringToCoTaskMemUTF8(output.ToString()) : IntPtr.Zero;
        }
        catch { return IntPtr.Zero; }
    }

    private static bool CouldBeEnglish(string raw)
    {
        if (lexicon.IsOwn(raw)) return true;
        var listed = lexicon.Listed;
        var range = listed.All;
        for (int i = 0; i < raw.Length; i++)
        {
            range = listed.GoingOnWith(range, i, raw[i]);
            if (range.First >= range.End) return false;
            // A complete English stem can continue into a compound such as garage + band.
            if (i >= 3 && listed.Length(range.First) == i + 1 && lexicon.IsEnglish(raw.AsSpan(0, i + 1))) return true;
        }
        return true;
    }

    [UnmanagedCallersOnly(EntryPoint = "offline_preview")]
    public static IntPtr Preview(IntPtr input)
    {
        try
        {
            var raw = Marshal.PtrToStringUTF8(input)!;
            if (raw.Length < 5 || raw.Any(c => c is < 'a' or > 'z') || CouldBeEnglish(raw)) return IntPtr.Zero;
            var detector = create!();
            var reading = detector.Romaji.Convert(raw);
            var units = reading.Units;
            if (units.Count == 0 || units.Any(u => !u.IsKana)) return IntPtr.Zero;

            // Bound reclassification to the last three units, enough for にゅ・う・りょ before 入力.
            for (int i = units.Count; i >= Math.Max(1, units.Count - 3); i--)
            {
                int split = i == units.Count ? raw.Length - reading.Pending.Length : units[i].RawStart;
                if (split == raw.Length) continue;
                if (split < 4) break;
                var words = detector.ReadWords(raw[..split]).Words;
                if (!words.Any() || words.Any(w => w.Kind != SpanKind.Japanese || w.Surface.Length == 0)) continue;
                var tail = string.Concat(units.Skip(i).Select(u => u.Text));
                return Marshal.StringToCoTaskMemUTF8(string.Concat(words.Select(w => w.Surface)) + tail + reading.Pending);
            }
            return IntPtr.Zero;
        }
        catch { return IntPtr.Zero; }
    }

    [UnmanagedCallersOnly(EntryPoint = "offline_candidates")]
    public static IntPtr Candidates(IntPtr input)
    {
        try
        {
            var raw = Marshal.PtrToStringUTF8(input)!;
            var detector = create!();
            var clauses = new List<string[]>();
            var run = new List<KeyWord>();
            foreach (var w in detector.ReadWords(raw).Words)
            {
                if (w.Kind == SpanKind.Japanese) run.Add(w);
                else
                {
                    AddJapanese(clauses, detector.Romaji, raw, run);
                    run.Clear();
                    clauses.Add([raw[w.Start..w.End]]);
                }
            }
            AddJapanese(clauses, detector.Romaji, raw, run);
            var json = JsonSerializer.Serialize(clauses, CandidateJson.Default.ListStringArray);
            return Marshal.StringToCoTaskMemUTF8(json);
        }
        catch { return IntPtr.Zero; }
    }

    private static void AddJapanese(List<string[]> clauses, RomajiConverter romaji, string raw, List<KeyWord> run)
    {
        if (run.Count == 0) return;
        var readings = run.Select(w => w.Reading ?? romaji.Convert(raw.AsSpan(w.Start, w.End - w.Start),
            true, w.LoneNs.Select(n => n - w.Start).ToArray()).Kana).ToArray();
        var segments = converter.Convert(string.Concat(readings), null, 32, TextBefore.Nothing);
        int start = clauses.Count;
        int word = 0;
        var preview = new StringBuilder();
        foreach (var segment in segments)
        {
            int covered = 0;
            while (covered < segment.Reading.Length && word < run.Count)
            {
                var w = run[word];
                preview.Append(w.Surface.Length == 0 ? raw[w.Start..w.End] : w.Surface);
                covered += readings[word++].Length;
            }
            if (covered != segment.Reading.Length)
            {
                // The kana lattice can split a detected word. Preserve that word as one selection.
                clauses.RemoveRange(start, clauses.Count - start);
                for (int i = 0; i < run.Count; i++)
                {
                    var w = run[i];
                    var options = converter.Convert(readings[i], null, 32, TextBefore.Nothing);
                    string first = w.Surface.Length == 0 ? raw[w.Start..w.End] : w.Surface;
                    clauses.Add(options.Count == 1 ? Choices(first, options[0])
                        : first == readings[i] || readings[i].Length == 0 ? [first] : [first, readings[i]]);
                }
                return;
            }
            clauses.Add(Choices(preview.ToString(), segment));
            preview.Clear();
        }
    }

    private static string[] Choices(string preview, Segment segment) =>
        segment.Candidates.Select(c => c.Surface).Prepend(preview).Append(segment.Reading)
            .Where(s => s.Length > 0).Distinct().ToArray();

    [UnmanagedCallersOnly(EntryPoint = "offline_free")]
    public static void Free(IntPtr output) => Marshal.ZeroFreeCoTaskMemUTF8(output);
}
