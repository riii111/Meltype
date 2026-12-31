// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Meltype Contributors
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using Meltype.Engine.Conversion;
using Meltype.Engine.Detection;
using Meltype.Engine.Lexicon;
using Meltype.Engine.Romaji;

internal static class Engine
{
    private static Func<LanguageDetector>? create;

    [UnmanagedCallersOnly(EntryPoint = "offline_open")]
    public static int Open(IntPtr path)
    {
        try
        {
            var root = Marshal.PtrToStringUTF8(path)!;
            var dictionary = SystemDictionary.Load(Path.Combine(root, "meltype.dic"));
            var romaji = new RomajiConverter(RomajiTable.CreateStandard());
            var words = LanguageLexicon.Load(dictionary, romaji, root);
            var converter = new KanaKanjiConverter(dictionary);
            // LanguageDetector caches the previous input. Never share it across calls.
            create = () => new LanguageDetector(words, romaji, converter);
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

    [UnmanagedCallersOnly(EntryPoint = "offline_free")]
    public static void Free(IntPtr output) => Marshal.ZeroFreeCoTaskMemUTF8(output);
}
