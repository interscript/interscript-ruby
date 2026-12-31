# Copyright 2026 Interscript Project. BSD-3-Clause (see LICENSE).
"""IS-1 v2 §6 R6.2–R6.5 — dependency alias scoping in the py runtime.

The Ruby reference and the Rust portable engine scope dependency
aliases as:

- R6.2 an UNALIASED dependency (`dependency "x"`) is a library import:
  its own aliases join the bare alias scope (own aliases win over
  imported ones);
- R6.3 an ALIASED dependency (`dependency "x" as dep`) is NOT an
  import: its aliases are reachable only through the qualified form
  `<alias>.<name>`, and a bare reference is a named error
  (MapLogicError "Alias <name> not found");
- R6.4 `<alias>.<name>` resolves in the dependency document's imported
  scope (its own aliases, then its imports);
- R6.5 an alias inside `any(...)` resolves in class context: a local
  charset-valued alias stays a set, a string-valued alias matches as a
  sequence, and an imported string alias is a per-character set.

Vectors mirror interscript-ruby spec/isc/semantics_spec.rb:
tst-alias-imp-1, tst-alias-qual-1, tst-alias-bare-1, tst-alias-any-1,
tst-alias-any-2.
"""

from __future__ import annotations

import pytest

from interscript._ir_types import (
    AliasItem,
    CompiledMap,
    Stage,
    StringItem,
    SubRule,
)
from interscript.errors import MapLogicError
from interscript.executor import execute_stage
from interscript.isc import isc_to_compiled_map, parse_isc

LIB = "py-alias-lib"
LIB_SRC = (
    'system "py-alias-lib" {\n'
    "aliases {\n"
    '  idx = any("a".."e")\n'
    '  mark = "!"\n'
    "}\n"
    "}\n"
)


class _Resolver:
    def __init__(self, maps: dict[str, CompiledMap]) -> None:
        self._maps = maps

    def load(self, system_code: str) -> CompiledMap:
        return self._maps[system_code]


def _compile(sources: dict[str, str]) -> tuple[dict[str, CompiledMap], _Resolver]:
    docs: dict[str, object] = {}

    def resolve_dependency(target: str):
        return docs.get(target)

    for code, src in sources.items():
        docs[code] = parse_isc(src, filename=code, resolve_dependency=resolve_dependency)
    compiled = {code: isc_to_compiled_map(doc) for code, doc in docs.items()}
    return compiled, _Resolver(compiled)


def _run(sources: dict[str, str], code: str, text: str) -> str:
    compiled, resolver = _compile(sources)
    return execute_stage(compiled[code], "main", text, resolver)


def _sources(code: str, body: str) -> dict[str, str]:
    return {
        LIB: LIB_SRC,
        code: f'system "{code}" {{\n{body}\n}}\n',
    }


class TestUnaliasedDependencyImport:
    def test_bare_alias_resolves_from_unaliased_dependency(self):
        code = "py-alias-imp-1"
        sources = _sources(
            code,
            f'dependency "{LIB}"\nstage main {{ parallel {{ sub idx "V" }} }}',
        )
        assert _run(sources, code, "az") == "Vz"
        assert _run(sources, code, "zx") == "zx"

    def test_own_alias_wins_over_imported(self):
        code = "py-alias-shadow-1"
        sources = _sources(
            code,
            f'dependency "{LIB}"\naliases {{ idx = "z" }}\n'
            'stage main { parallel { sub idx "V" } }',
        )
        # local idx = "z" shadows the imported any("a".."e")
        assert _run(sources, code, "az") == "aV"
        assert _run(sources, code, "ab") == "ab"

    def test_imported_string_alias_in_class_position_is_a_charset(self):
        sources = {
            "py-alias-charset-lib": (
                'system "py-alias-charset-lib" {\naliases { vowels = "aeiou" }\n}\n'
            ),
            "py-alias-charset-imp": (
                'system "py-alias-charset-imp" {\n'
                'dependency "py-alias-charset-lib"\n'
                "stage main {\n"
                '  sub { from "x" to "X" before any(vowels) }\n'
                "}\n"
                "}\n"
            ),
        }
        assert _run(sources, "py-alias-charset-imp", "ax") == "aX"
        assert _run(sources, "py-alias-charset-imp", "qx") == "qx"


class TestAliasedDependencyQualifiedAlias:
    def test_qualified_alias_resolves_through_the_dependency(self):
        code = "py-alias-qual-1"
        sources = _sources(
            code,
            f'dependency "{LIB}" as dep\n'
            'stage main { parallel { sub dep.idx "V" } }',
        )
        assert _run(sources, code, "az") == "Vz"
        assert _run(sources, code, "zx") == "zx"

    def test_qualified_alias_in_to_position(self):
        code = "py-alias-qual-to-1"
        sources = _sources(
            code,
            f'dependency "{LIB}" as dep\nstage main {{ parallel {{ sub "z" dep.mark }} }}',
        )
        assert _run(sources, code, "az") == "a!"

    def test_bare_alias_from_aliased_dependency_is_an_error(self):
        code = "py-alias-bare-1"
        sources = _sources(
            code,
            f'dependency "{LIB}" as dep\nstage main {{ parallel {{ sub idx "V" }} }}',
        )
        with pytest.raises(MapLogicError, match="Alias idx not found"):
            _run(sources, code, "az")

    def test_undeclared_dependency_alias_is_an_error(self):
        code = "py-alias-ghost-1"
        sources = _sources(code, 'stage main { parallel { sub ghost.idx "V" } }')
        with pytest.raises(MapLogicError, match=r"Alias ghost\.idx not found"):
            _run(sources, code, "az")

    def test_qualified_alias_reaches_the_dependencys_imports(self):
        sources = {
            "py-alias-lib1": (
                'system "py-alias-lib1" {\naliases { digitish = any("0".."9") }\n}\n'
            ),
            "py-alias-lib2": (
                'system "py-alias-lib2" {\n'
                'dependency "py-alias-lib1"\naliases { mark = "!" }\n}\n'
            ),
            "py-alias-qual-chain": (
                'system "py-alias-qual-chain" {\n'
                'dependency "py-alias-lib2" as dep\n'
                'stage main { parallel { sub dep.digitish "N" } }\n'
                "}\n"
            ),
        }
        assert _run(sources, "py-alias-qual-chain", "a7b") == "aNb"

    def test_legacy_ir_alias_forms_both_resolve(self):
        # Ruby's JsonIR spells a qualified reference as name+map; the
        # pre-ruling py action layer spelled it dotted in name. Both
        # resolve as <map>.<name>.
        lib = isc_to_compiled_map(
            parse_isc(LIB_SRC, filename=LIB)
        )
        for item in (
            AliasItem(name="idx", map="dep"),
            AliasItem(name="dep.idx"),
        ):
            m = CompiledMap(
                schema_version=1,
                system_code="py-alias-legacy",
                dependencies=(LIB,),
                dependency_imports=(),
                dependency_aliases={"dep": LIB},
                stages=(
                    Stage(
                        name="main",
                        rules=(SubRule(from_=item, to=StringItem(value="V")),),
                    ),
                ),
                aliases={},
                functions={},
            )
            assert execute_stage(m, "main", "az", _Resolver({LIB: lib})) == "Vz"


class TestAnyAliasClassContext:
    def test_local_range_alias_is_a_character_set(self):
        code = "py-alias-any-1"
        sources = {
            code: (
                f'system "{code}" {{\n'
                'aliases { vow = any("a".."e") }\n'
                'stage main { parallel { sub any(vow) "V" } }\n'
                "}\n"
            )
        }
        assert _run(sources, code, "aei") == "VVi"

    def test_local_string_alias_matches_as_a_sequence(self):
        code = "py-alias-any-2"
        sources = {
            code: (
                f'system "{code}" {{\n'
                'aliases { vow = "aeiou" }\n'
                'stage main { parallel { sub any(vow) "V" } }\n'
                "}\n"
            )
        }
        assert _run(sources, code, "xaeiouy") == "xVy"
        assert _run(sources, code, "abcx") == "abcx"


class TestIrDependencyScopingFields:
    def test_map_from_json_decodes_scoping_and_legacy_fallback(self):
        from interscript._ir_types import map_from_json

        base = {
            "schemaVersion": 1,
            "systemCode": "py-alias-ir",
            "dependencies": [LIB],
            "stages": [],
            "aliases": {},
            "functions": {},
        }
        scoped = map_from_json({**base, "dependencyImports": [], "dependencyAliases": {"dep": LIB}})
        assert scoped.dependency_imports == ()
        assert scoped.dependency_aliases == {"dep": LIB}
        # Legacy IR (no scoping fields): dependency_imports is None and
        # every declared dependency is treated as an import.
        legacy = map_from_json(base)
        assert legacy.dependency_imports is None
        assert legacy.dependency_aliases == {}

    def test_legacy_ir_treats_every_dependency_as_an_import(self):
        lib = isc_to_compiled_map(parse_isc(LIB_SRC, filename=LIB))
        m = CompiledMap(
            schema_version=1,
            system_code="py-alias-legacy-import",
            dependencies=(LIB,),
            stages=(
                Stage(
                    name="main",
                    rules=(SubRule(from_=AliasItem(name="idx"), to=StringItem(value="V")),),
                ),
            ),
            aliases={},
            functions={},
        )
        assert execute_stage(m, "main", "az", _Resolver({LIB: lib})) == "Vz"
