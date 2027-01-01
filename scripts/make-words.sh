#!/bin/zsh
# Makes Resources/Words.txt: German and English everyday words, so that the app knows on every Mac which words can't be names.
# The words come from wordfreq (CC BY-SA 4.0). Which of them are everyday words is asked from the dictionaries of this Mac, which must have both languages.
# One word a line, sorted by bytes. "+": an English word. German nouns are only there if they are English or a form of another word, too: many are surnames ("Falke", "Adler",
# "Linde"), and adding the 19,000 that are far from any surname changed nothing in 735 documents.
# Usage: scripts/make-words.sh     Needs uv and a few minutes. Afterwards run Tests/Everyday/compare.py with the build before.
set -e; cd "${0:A:h}/.."; out=$PWD/Resources/Words.txt; work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; cd "$work"
cat > words.py <<'P'
import gzip, re, sys, msgpack, importlib.metadata as m
data = m.distribution("wordfreq").locate_file("wordfreq/data"); seen = set()
for l in ("de", "en"):
    for bucket in msgpack.unpackb(gzip.open(data / f"large_{l}.msgpack.gz").read(), raw=False)[1:]: seen |= {w for w in bucket if len(w) > 1 and re.fullmatch(r"[^\W\d_]+(?:['’-][^\W\d_]+)*", w)}
print("\n".join(sorted(seen)))
P
cat > ask.swift <<'P'
import NaturalLanguage
guard let german = NLEmbedding.wordEmbedding(for: .german), let english = NLEmbedding.wordEmbedding(for: .english) else { fatalError("This Mac doesn't have both dictionaries yet. Try again in a few minutes.") }
let words = Array(AnyIterator { readLine() }); var out = [String?](repeating: nil, count: words.count)
func flag(_ w: String) -> String? {
    if english.contains(w) { return "+" }; if german.contains(w) { return "" }
    if w.count > 4 { let t = NLTagger(tagSchemes: [.lemma]); t.string = w
        for l in [NLLanguage.german, .english] { t.setLanguage(l, range: w.startIndex..<w.endIndex); if let lemma = t.tag(at: w.startIndex, unit: .word, scheme: .lemma).0?.rawValue.lowercased(), lemma != w, german.contains(lemma) || english.contains(lemma) { return "" } } }
    return nil
}
out.withUnsafeMutableBufferPointer { p in nonisolated(unsafe) let p = p; DispatchQueue.concurrentPerform(iterations: 64) { k in for i in stride(from: k, to: words.count, by: 64) { p[i] = flag(words[i]) } } }
for (w, f) in zip(words, out) { if let f { print(w + "\t" + f) } }
P
swiftc -O ask.swift -o ask; uv run -q --with wordfreq==3.1.1 python -I words.py | ./ask > flagged.txt
python3 -I -c 'import sys; r = sorted((a.encode(), b) for a, b in (l.rstrip("\n").split("\t") for l in open("flagged.txt", encoding="utf8"))); open(sys.argv[1], "wb").write(b"".join(a + b.encode() + b"\n" for a, b in r)); print(len(r), "words")' "$out"
