import Testing
@testable import ETCore

/// A delivery's diff as the changes page shows it (docs/PLAN-review.md §4).
@Suite struct UnifiedDiffTests {
    /// What `git diff -M -U3 --no-color` printed for a branch with a change,
    /// a rename with a change, a new file, a deleted one and a binary one.
    static let diff = """
        diff --git a/src/board.rs b/src/board.rs
        index 1111111..2222222 100644
        --- a/src/board.rs
        +++ b/src/board.rs
        @@ -10,6 +10,7 @@ fn accept() {
             let a = 1;
             let b = 2;
        -    let c = 3;
        +    let c = 4;
        +    let d = 5;
             let e = 6;
             let f = 7;
             let g = 8;
        @@ -40 +41 @@ fn revise() {
        -old
        +new
        \\ No newline at end of file
        diff --git a/docs/old name.md b/docs/new name.md
        similarity index 90%
        rename from docs/old name.md
        rename to docs/new name.md
        index 3333333..4444444 100644
        --- a/docs/old name.md\t
        +++ b/docs/new name.md\t
        @@ -1,2 +1,2 @@
         # Title
        -text
        +more text
        diff --git a/new.txt b/new.txt
        new file mode 100644
        index 0000000..5555555
        --- /dev/null
        +++ b/new.txt
        @@ -0,0 +1,2 @@
        +one
        +two
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        index 6666666..0000000
        --- a/gone.txt
        +++ /dev/null
        @@ -1,3 +0,0 @@
        -a
        -b
        -c
        diff --git a/logo.png b/logo.png
        index 7777777..8888888 100644
        Binary files a/logo.png and b/logo.png differ
        diff --git "a/caf\\303\\251.txt" "b/caf\\303\\251.txt"
        index 9999999..aaaaaaa 100644
        --- "a/caf\\303\\251.txt"
        +++ "b/caf\\303\\251.txt"
        @@ -1 +1 @@
        -x
        +y

        """

    @Test func filesAndTheirChanges() {
        let files = UnifiedDiff.parse(Self.diff)
        #expect(files.map(\.path) == ["src/board.rs", "docs/new name.md", "new.txt", "gone.txt", "logo.png", "café.txt"])
        #expect(files.map(\.change) == [.modified, .renamed, .added, .deleted, .modified, .modified])
        #expect(files[1].oldPath == "docs/old name.md")
        #expect(files.filter { $0.oldPath != nil }.count == 1)
        #expect(files.map(\.binary) == [false, false, false, false, true, false])
        #expect(files.map(\.hunks.count) == [2, 1, 1, 1, 0, 1])
    }

    @Test func linesHaveTheirNumbers() {
        let hunk = UnifiedDiff.parse(Self.diff)[0].hunks[0]
        #expect((hunk.oldStart, hunk.oldCount, hunk.newStart, hunk.newCount) == (10, 6, 10, 7))
        #expect(hunk.section == "fn accept() {")
        #expect(hunk.place == "10-16")
        let removed = hunk.lines[2]
        #expect((removed.kind, removed.text, removed.old, removed.new) == (.removed, "    let c = 3;", 12, nil))
        let added = hunk.lines[4]
        #expect((added.kind, added.text, added.old, added.new) == (.added, "    let d = 5;", nil, 13))
        let last = hunk.lines[7]
        #expect((last.kind, last.old, last.new) == (.context, 15, 16))
    }

    @Test func aCountLeftOutIsOne() {
        let hunk = UnifiedDiff.parse(Self.diff)[0].hunks[1]
        #expect((hunk.oldStart, hunk.oldCount, hunk.newStart, hunk.newCount) == (40, 1, 41, 1))
        #expect(hunk.place == "41")
        #expect(hunk.lines.map(\.kind) == [.removed, .added, .note])
    }

    @Test func aHunkThatOnlyRemovesHasTheOldPlace() {
        let hunk = UnifiedDiff.parse(Self.diff)[3].hunks[0]
        #expect(hunk.place == "1-3 (before)")
    }

    /// The diff is cut at the start of a file; a cut inside a hunk must not
    /// lose what came before.
    @Test func aCutDiffKeepsWhatCame() {
        let cut = String(Self.diff.prefix(through: Self.diff.range(of: "+    let d = 5;")!.upperBound))
        let files = UnifiedDiff.parse(cut)
        #expect(files.count == 1)
        #expect(files[0].hunks[0].lines.count == 5)
        #expect(UnifiedDiff.parse("").isEmpty)
        #expect(UnifiedDiff.parse("not a diff\n").isEmpty)
    }

    @Test func headerPathsWithSpaces() {
        #expect(UnifiedDiff.headerPaths("a/x y.txt b/x y.txt") == ("x y.txt", "x y.txt"))
        // A name with " b/" in it, on both sides.
        #expect(UnifiedDiff.headerPaths("a/q b/r b/q b/r") == ("q b/r", "q b/r"))
        #expect(UnifiedDiff.unquote("\"tab\\there\"") == "tab\there")
    }

    // MARK: - Quotes for the Revise draft

    @Test func aHunkQuotesItsPlaceAndLines() {
        let file = UnifiedDiff.parse(Self.diff)[0]
        #expect(DiffQuote.hunk(file.hunks[1], in: file) == """
            src/board.rs:41
            > -old
            > +new
            """)
    }

    @Test func aLongHunkIsCut() {
        let lines = (1...25).map { DiffLine(id: $0 - 1, kind: .added, text: "line \($0)", new: $0) }
        let hunk = DiffHunk(id: 0, oldStart: 0, oldCount: 0, newStart: 1, newCount: 25, section: "", lines: lines)
        let quote = DiffQuote.hunk(hunk, in: DiffFile(path: "a.txt", change: .added))
        let quoted = quote.split(separator: "\n")
        #expect(quoted.first == "a.txt:1-25")
        #expect(quoted.count == 1 + DiffQuote.maxLines + 1)
        #expect(quoted.last == "> … 5 more lines")
    }

    @Test func oneLineQuotesItsNumber() {
        let file = UnifiedDiff.parse(Self.diff)[0]
        let hunk = file.hunks[0]
        #expect(DiffQuote.line(hunk.lines[4], in: file) == "src/board.rs:13\n> +    let d = 5;")
        #expect(DiffQuote.line(hunk.lines[2], in: file) == "src/board.rs:12 (before)\n> -    let c = 3;")
        #expect(DiffQuote.line(hunk.lines[0], in: file) == "src/board.rs:10\n>      let a = 1;")
    }

    @Test func aQuoteGoesAtTheEndOfTheDraft() {
        #expect(DiffQuote.adding("a.txt:3\n> +x", to: "") == "a.txt:3\n> +x\n")
        #expect(DiffQuote.adding("a.txt:3\n> +x", to: "Two things.\n \n") == "Two things.\n\na.txt:3\n> +x\n")
    }
}
