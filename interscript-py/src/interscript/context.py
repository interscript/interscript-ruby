# Copyright 2026 Interscript Project. BSD-3-Clause (see LICENSE).
"""Mutable execution context — port of interscript-ts's
`src/runtime/context.ts`.

Holds the in-flight string, the active compiled map, the alias
resolution cache, and the map loader used for dependency resolution.
"""

from __future__ import annotations

from typing import Protocol

from ._ir_types import CompiledMap, Item
from .errors import MapNotFoundError


class MapResolver(Protocol):
    """Anything that can resolve a system code to a CompiledMap."""

    def load(self, system_code: str) -> CompiledMap: ...


class ExecutionContext:
    """State carried through one stage execution.

    `language` is the ISC-WF-1 W3 caller-selected language (§5.1); it
    flows across `run` boundaries and is validated against each map's
    own `languages` declaration by `effective_language`.
    """

    def __init__(
        self,
        map_: CompiledMap,
        current: str,
        loader: MapResolver | None = None,
        language: str | None = None,
    ) -> None:
        self.map = map_
        self.current = current
        self.loader = loader
        self.language = language
        self._alias_cache: dict[str, Item] = {}

    @property
    def effective_language(self) -> str | None:
        """The selected language when it is declared by the active map,
        else None. Per ISC-WF-1 §5.1, selecting a language the map does
        not declare makes every `when` guard INERT (as if unset)."""
        if self.language is None or not self.map.languages:
            return None
        return self.language if self.language in self.map.languages else None

    def _imports(self, map_: CompiledMap) -> tuple[str, ...]:
        """The targets whose aliases join the bare alias scope: only the
        UNALIASED dependency declarations (IS-1 v2 R6.2). A legacy IR
        without `dependency_imports` treats every dependency as an
        import (the pre-ruling behaviour)."""
        if map_.dependency_imports is not None:
            return map_.dependency_imports
        return map_.dependencies

    def _resolve_in_scope(self, map_: CompiledMap, name: str) -> Item | None:
        """`Document#imported_aliases[name]`: the map's own aliases
        first, then each imported (unaliased) dependency's OWN aliases
        (own aliases win over imported ones; one level, matching ruby's
        `d.document.aliases.merge(aliases)`)."""
        resolved = map_.aliases.get(name)
        if resolved is not None or self.loader is None:
            return resolved
        for dep in self._imports(map_):
            try:
                dep_map = self.loader.load(dep)
            except MapNotFoundError:
                continue
            dep_alias = dep_map.aliases.get(name)
            if dep_alias is not None:
                return dep_alias
        return None

    def resolve_alias(self, name: str) -> Item | None:
        """Resolve an alias per IS-1 v2 R6.2–R6.4:
        - `<alias>.<name>`: qualified through the dependency declared
          `as <alias>`; resolves the dependency document's own alias
          (then its imported aliases), never the current map;
        - bare name: the current map's own aliases, then the aliases of
          UNALIASED dependency declarations only (aliased dependencies
          are not imports; a bare reference to them is an error)."""
        if name in self._alias_cache:
            return self._alias_cache[name]
        if "." in name:
            prefix, rest = name.split(".", 1)
            target = self.map.dependency_aliases.get(prefix)
            resolved: Item | None = None
            if target is not None and self.loader is not None:
                dep_map = self.load_dependency(target)
                resolved = self._resolve_in_scope(dep_map, rest)
        else:
            resolved = self._resolve_in_scope(self.map, name)
        if resolved is not None:
            self._alias_cache[name] = resolved
        return resolved

    def with_map(self, map_: CompiledMap) -> ExecutionContext:
        """Spawn a context for a different map (run rule with docName);
        same loader and language selection, fresh alias cache."""
        return ExecutionContext(map_, self.current, self.loader, self.language)

    def load_dependency(self, system_code: str) -> CompiledMap:
        if self.loader is None:
            raise MapNotFoundError(
                system_code,
                load_paths=["<no loader configured for dependency resolution>"],
            )
        return self.loader.load(system_code)
