# Vendored magnus 0.9.4

`magnus` 0.9.4 from crates.io (MIT, https://github.com/matsadler/magnus),
copied here minus its examples, tests and dev-dependencies: `src/`,
`build.rs`, `LICENSE`, `README.md`, and a `Cargo.toml` reduced to the
package, lib, features, dependencies and build-dependencies sections. The
optional `bytes` and `chrono` dependencies are dropped (their features stay
declared, empty): the extension uses magnus's default features only.

## Why it is vendored

Ruby 4.1 widens the C API's length/index arguments from `long` to
`rb_len_t` — `int64_t` where `long` is 32-bit, i.e. Windows. magnus 0.9.4
passes `c_long` at those call sites, so it compiles against Ruby 4.1 on
LP64 platforms (where `c_long` is 64-bit) but not for `x64-mingw-ucrt`:
38 `mismatched types` / `casting &mut i32 as *mut i64` errors.

`patch_rb_len_t.rb` is the whole difference from the pristine crate: it introduces
the `rb_len_t` alias (`rb_sys::rb_len_t` under `ruby_gte_4_1`, `c_long`
otherwise — a no-op everywhere but Ruby 4.1 on Windows) and uses it at
those 38 call sites. No behaviour changes on Ruby 3.3–4.0.

## When to drop it

As soon as a magnus release carries the `rb_len_t` fix upstream, replace
the path dependency in `ext/interscript_native/Cargo.toml` with the
crates.io version and delete this directory.
