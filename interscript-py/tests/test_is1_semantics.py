# Copyright 2026 Interscript Project. BSD-3-Clause (see LICENSE).
"""IS-1 v2 §10 R10.1 and §7 R7.2/R7.3 — fn literals in `to`, and the
`word_boundary` / `non_boundary` primitives.

WO80/A4 §15 items 4 and 5 closed (2027-01-01):

- R10.1: a `to` fn literal (upcase/downcase/title_case/reverse/strip/
  swapcase) applies the function to the MATCHED text, sequentially and
  in parallel blocks (trie path and megaregexp fallback). A parallel
  block carrying a fn literal stays on the trie path so §3
  last-declared-wins for duplicate `from`s is preserved.
- R7.2/R7.3: `word_boundary` is the grammar-token synonym of `boundary`
  (`\\b`); `non_boundary` is the grammar-token synonym of
  `non_word_boundary` (`\\B`).

The vectors mirror `interscript-ruby spec/isc/semantics_spec.rb` and
the ts host tests.
"""

from __future__ import annotations

from typing import ClassVar

from interscript.executor import execute_stage
from interscript.isc import isc_to_compiled_map, parse_isc


class _Resolver:
    def __init__(self, maps):
        self._maps = maps

    def load(self, code):
        return self._maps.get(code)


def run_isc(body: str, text: str) -> str:
    src = (
        'system "T:tst:xx-Latn:Latn:1" {\n'
        "  metadata { authority_id tst; id 1; language iso-639-2:xx;"
        " source_script Latn; destination_script Latn }\n"
        f"  {body}\n"
        "}\n"
    )
    doc = parse_isc(src, filename="tst.isc")
    compiled = isc_to_compiled_map(doc)
    return execute_stage(compiled, "main", text, _Resolver({doc.system_code: compiled}))


class TestFnLiteralsInTo:
    """R10.1 — the function applies to the matched text."""

    CASES: ClassVar[list[tuple[str, str, str]]] = [
        ('sub "a" upcase', "abca", "AbcA"),
        ('sub "A" downcase', "AbA", "aba"),
        ('sub "ab" reverse', "abab", "baba"),
        ('sub " a " strip', "x a y", "xay"),
        ('sub "aB" swapcase', "aBx", "Abx"),
        ('sub "ab" title_case', "ab cd", "Ab cd"),
    ]

    def test_sequential(self) -> None:
        for rule, text, expected in self.CASES:
            assert run_isc(f"stage main {{ {rule} }}", text) == expected

    def test_parallel_trie(self) -> None:
        for rule, text, expected in self.CASES:
            assert run_isc(f"stage main {{ parallel {{ {rule} }} }}", text) == expected

    def test_parallel_any_class(self) -> None:
        # tst-up-1
        assert (
            run_isc(
                'stage main { parallel { sub { from any("a".."c") to upcase } } }',
                "abc",
            )
            == "ABC"
        )

    def test_parallel_megaregexp(self) -> None:
        assert (
            run_isc(
                'stage main { parallel { sub { from any("a".."c") to upcase before "x" } } }',
                "xabc",
            )
            == "xAbc"
        )
        assert (
            run_isc(
                'stage main { parallel { sub { from "c" to upcase after "x" } } }',
                "abcx",
            )
            == "abCx"
        )
        assert (
            run_isc(
                'stage main { parallel { sub { from "ab" to reverse after "x" } } }',
                "abx",
            )
            == "bax"
        )
        assert (
            run_isc(
                'stage main { parallel { sub { from "ab" to title_case after "x" } } }',
                "abx",
            )
            == "Abx"
        )

    def test_parallel_duplicates_stay_trie_last_wins(self) -> None:
        # §3 duplicate-from precedence still applies with a fn literal.
        assert (
            run_isc('stage main { parallel { sub "a" upcase sub "a" "2" } }', "a")
            == "2"
        )
        assert (
            run_isc('stage main { parallel { sub "a" "1" sub "a" upcase } }', "a")
            == "A"
        )


class TestBoundaryPrimitives:
    """R7.2/R7.3 — the grammar-token synonyms resolve."""

    def test_word_boundary_synonym(self) -> None:
        assert run_isc('stage main { sub word_boundary "X" }', "a b") == "XaX XbX"
        assert run_isc('stage main { sub boundary "X" }', "a b") == "XaX XbX"

    def test_non_boundary_synonym(self) -> None:
        assert run_isc('stage main { sub non_boundary "X" }', "ab cd") == "aXb cXd"
        assert (
            run_isc('stage main { sub non_word_boundary "X" }', "ab cd") == "aXb cXd"
        )

    def test_parallel(self) -> None:
        assert (
            run_isc(
                'stage main { parallel { sub { from "d" + word_boundary to "D" } } }',
                "d a",
            )
            == "D a"
        )
        assert (
            run_isc(
                'stage main { parallel { sub { from "d" + word_boundary to "D" } } }',
                "da",
            )
            == "da"
        )
        assert (
            run_isc(
                'stage main { parallel { sub { from "a" + non_boundary to "A" } } }',
                "ab",
            )
            == "Ab"
        )
        assert (
            run_isc(
                'stage main { parallel { sub { from "a" + non_boundary to "A" } } }',
                "a b",
            )
            == "a b"
        )
