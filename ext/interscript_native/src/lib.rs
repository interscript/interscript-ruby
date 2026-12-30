//! The native Ruby binding for the interscript engine (magnus / rb-sys).
//!
//! The gem's native engine: the interscript-rs core as a cargo dependency
//! (`interscript`, pinned by `Cargo.lock`), behind the same engine the C
//! ABI and the `.wasm` module wrap. `Interscript::NativeEngine` is the
//! Ruby-side class over this module (lib/interscript/native_engine.rb).
//!
//! Ruby surface (module `InterscriptNative`):
//!
//! ```ruby
//! engine = InterscriptNative::Engine.new
//! engine.load_map("iso-rus-Cyrl-Latn-9-1995", File.read(path))
//! engine.transliterate("iso-rus-Cyrl-Latn-9-1995", "Кириллица") # => "Kirillica"
//! engine.transliterate_each("bgnpcgn-syc-Syrc-Latn-2011", "ܘ")  # => ["w", "ū"]
//! engine.transliterate_reverse("iso-rus-Cyrl-Latn-9-1995", "Kirillica")
//! engine.detect("привет", "privet", ["icao-ukr-Cyrl-Latn-9303"]) # => {"icao-ukr-Cyrl-Latn-9303" => 1}
//! InterscriptNative.version
//! InterscriptNative.map_dependencies(source) # => { "tlib" => nil, ... }
//! ```

use interscript_rs::detector::{levenshtein, Detection};
use magnus::{
    define_module, function, method, prelude::*, Error, ExceptionClass, RClass, RHash, RModule, Ruby,
};
use std::cell::RefCell;

#[magnus::wrap(class = "InterscriptNative::Engine", free_immediately)]
struct Engine(RefCell<interscript_rs::Engine>);

// The engine keeps its parsed documents behind `Rc`, so it is not `Send` by
// construction. magnus's typed-data bound requires `Send`; a Ruby object is
// only ever touched with the GVL held, so no two threads can reach this value
// at once. The impl only satisfies the bound.
unsafe impl Send for Engine {}

fn engine_new(_ruby: &Ruby) -> Engine {
    Engine(RefCell::new(interscript_rs::Engine::new()))
}

// The engine's version, not this crate's: it is what the C ABI and the wasm
// facade report, so every host of the engine names the same thing.
fn version() -> String {
    interscript_rs::VERSION.to_string()
}

fn exception_class(ruby: &Ruby, name: &str) -> Result<ExceptionClass, Error> {
    let module: RModule = ruby.class_object().const_get("InterscriptNative")?;
    let class: RClass = module.const_get(name)?;
    ExceptionClass::from_value(class.as_value())
        .ok_or_else(|| Error::new(ruby.exception_runtime_error(), format!("{name} is not an exception class")))
}

fn to_rb(ruby: &Ruby, e: interscript_rs::Error) -> Error {
    let name = match &e {
        interscript_rs::Error::Parse { .. } => "ParseError",
        interscript_rs::Error::MapNotFound(_) => "MapNotFoundError",
        interscript_rs::Error::DependencyCycle(_) => "DependencyCycleError",
        interscript_rs::Error::Unsupported(_) => "UnsupportedError",
        interscript_rs::Error::MapLogic(_) => "MapLogicError",
        interscript_rs::Error::Model(_) => "ModelError",
        interscript_rs::Error::Io(_) => "IoError",
    };
    let message = e.to_string();
    match exception_class(ruby, name) {
        Ok(class) => Error::new(class, message),
        Err(_) => Error::new(ruby.exception_runtime_error(), message),
    }
}

fn info_hash(ruby: &Ruby, info: interscript_rs::MapInfo) -> Result<RHash, Error> {
    let h = ruby.hash_new();
    h.aset("name", info.name)?;
    h.aset("system_code", info.system_code)?;
    h.aset("stages", info.stages)?;
    h.aset("rulesets", info.rulesets)?;
    h.aset("dependencies", info.dependencies)?;
    h.aset("languages", info.languages)?;
    h.aset("tests", info.tests)?;
    Ok(h)
}

impl Engine {
    fn load_map(ruby: &Ruby, rb_self: &Self, name: String, source: String) -> Result<RHash, Error> {
        let info = rb_self
            .0
            .borrow_mut()
            .load_map(&name, &source)
            .map_err(|e| to_rb(ruby, e))?;
        info_hash(ruby, info)
    }

    fn transliterate(
        ruby: &Ruby,
        rb_self: &Self,
        name: String,
        input: String,
    ) -> Result<String, Error> {
        rb_self
            .0
            .borrow()
            .transliterate(&name, &input)
            .map_err(|e| to_rb(ruby, e))
    }

    fn transliterate_stage(
        ruby: &Ruby,
        rb_self: &Self,
        name: String,
        stage: String,
        input: String,
        language: Option<String>,
    ) -> Result<String, Error> {
        rb_self
            .0
            .borrow()
            .transliterate_stage(&name, &stage, &input, language.as_deref())
            .map_err(|e| to_rb(ruby, e))
    }

    fn transliterate_lang(
        ruby: &Ruby,
        rb_self: &Self,
        name: String,
        input: String,
        language: String,
    ) -> Result<String, Error> {
        rb_self
            .0
            .borrow()
            .transliterate_lang(&name, &input, Some(&language))
            .map_err(|e| to_rb(ruby, e))
    }

    // Every result of the to-side `any(...)` alternatives, in Ruby's
    // enumeration order (the first choice varies slowest); the Ruby side
    // yields them from an Enumerator.
    fn transliterate_each(
        ruby: &Ruby,
        rb_self: &Self,
        name: String,
        input: String,
    ) -> Result<Vec<String>, Error> {
        let mut out = Vec::new();
        rb_self
            .0
            .borrow()
            .transliterate_each(&name, &input, &mut |s| out.push(s.to_string()))
            .map_err(|e| to_rb(ruby, e))?;
        Ok(out)
    }

    fn transliterate_each_stage(
        ruby: &Ruby,
        rb_self: &Self,
        name: String,
        stage: String,
        input: String,
        language: Option<String>,
    ) -> Result<Vec<String>, Error> {
        let mut out = Vec::new();
        rb_self
            .0
            .borrow()
            .transliterate_each_stage(&name, &stage, &input, language.as_deref(), &mut |s| {
                out.push(s.to_string())
            })
            .map_err(|e| to_rb(ruby, e))?;
        Ok(out)
    }

    // The resolved document REVERSED (`Document#reverse` parity, the
    // `iscrs reverse` mode), stage `main`, no language selection.
    fn transliterate_reverse(
        ruby: &Ruby,
        rb_self: &Self,
        name: String,
        input: String,
    ) -> Result<String, Error> {
        rb_self
            .0
            .borrow()
            .reverse_stage(&name, "main", &input, None)
            .map_err(|e| to_rb(ruby, e))
    }

    fn transliterate_reverse_stage(
        ruby: &Ruby,
        rb_self: &Self,
        name: String,
        stage: String,
        input: String,
        language: Option<String>,
    ) -> Result<String, Error> {
        rb_self
            .0
            .borrow()
            .reverse_stage(&name, &stage, &input, language.as_deref())
            .map_err(|e| to_rb(ruby, e))
    }

    // Rank the candidate maps over the ones this engine holds: every
    // candidate that transliterates `source` without error is scored by
    // Levenshtein distance to `destination` (the engine's own detector
    // metric) and ranked ascending, ties by map id — the ranking
    // `Interscript.detect` returns. The Ruby detector owns candidate
    // discovery (`Interscript.maps`, skip lists); this is the engine's
    // share of the detector.
    fn detect(
        ruby: &Ruby,
        rb_self: &Self,
        source: String,
        destination: String,
        names: Vec<String>,
    ) -> Result<RHash, Error> {
        let engine = rb_self.0.borrow();
        let mut ranked: Vec<Detection> = names
            .iter()
            .filter_map(|name| {
                engine.transliterate(name, &source).ok().map(|out| Detection {
                    map: name.clone(),
                    distance: levenshtein(&out, &destination),
                })
            })
            .collect();
        ranked.sort_by(|a, b| a.distance.cmp(&b.distance).then_with(|| a.map.cmp(&b.map)));
        let h = ruby.hash_new();
        for detection in ranked {
            h.aset(detection.map, detection.distance)?;
        }
        Ok(h)
    }

    fn map_names(_ruby: &Ruby, rb_self: &Self) -> Vec<String> {
        rb_self.0.borrow().map_names()
    }

    fn has_map(_ruby: &Ruby, rb_self: &Self, name: String) -> bool {
        rb_self.0.borrow().contains(&name)
    }

    fn run_map_tests(ruby: &Ruby, rb_self: &Self, name: String) -> Result<RHash, Error> {
        let report = rb_self
            .0
            .borrow()
            .run_tests(&name)
            .map_err(|e| to_rb(ruby, e))?;
        let h = ruby.hash_new();
        h.aset("passed", report.passed)?;
        h.aset("failed", report.failed)?;
        h.aset("failures", report.failures)?;
        Ok(h)
    }

    fn info(ruby: &Ruby, rb_self: &Self, name: String) -> Result<Option<RHash>, Error> {
        match rb_self.0.borrow().info(&name) {
            Some(info) => Ok(Some(info_hash(ruby, info)?)),
            None => Ok(None),
        }
    }
}

/// The `dependency "x"` targets a source declares, in order — the pure
/// parser helper a loader walks closures with (name => alias or nil).
fn map_dependencies(ruby: &Ruby, source: String) -> Result<RHash, Error> {
    let deps = interscript_rs::engine::dependencies(&source).map_err(|e| to_rb(ruby, e))?;
    let h = ruby.hash_new();
    for (name, alias) in deps {
        h.aset(name, alias)?;
    }
    Ok(h)
}

#[magnus::init]
fn init(ruby: &Ruby) -> Result<(), Error> {
    // Declare the extension Ractor-safe: every method here touches only its
    // receiver Engine (one per Ractor, never shared) or its arguments, and
    // the crate holds no process-global mutable state. Must run before the
    // method definitions it amends (ruby/ractor.h).
    unsafe { rb_sys::rb_ext_ractor_safe(true) };

    let module = define_module("InterscriptNative")?;
    module.define_singleton_method("version", function!(version, 0))?;
    module.define_singleton_method("map_dependencies", function!(map_dependencies, 1))?;

    let engine_class = module.define_class("Engine", ruby.class_object())?;
    engine_class.define_singleton_method("new", function!(engine_new, 0))?;
    engine_class.define_method("load_map", method!(Engine::load_map, 2))?;
    engine_class.define_method("transliterate", method!(Engine::transliterate, 2))?;
    engine_class.define_method("transliterate_stage", method!(Engine::transliterate_stage, 4))?;
    engine_class.define_method("transliterate_lang", method!(Engine::transliterate_lang, 3))?;
    engine_class.define_method("transliterate_each", method!(Engine::transliterate_each, 2))?;
    engine_class.define_method("transliterate_each_stage", method!(Engine::transliterate_each_stage, 4))?;
    engine_class.define_method("transliterate_reverse", method!(Engine::transliterate_reverse, 2))?;
    engine_class.define_method("transliterate_reverse_stage", method!(Engine::transliterate_reverse_stage, 4))?;
    engine_class.define_method("detect", method!(Engine::detect, 3))?;
    engine_class.define_method("map_names", method!(Engine::map_names, 0))?;
    engine_class.define_method("has_map?", method!(Engine::has_map, 1))?;
    engine_class.define_method("info", method!(Engine::info, 1))?;
    engine_class.define_method("run_map_tests", method!(Engine::run_map_tests, 1))?;

    let base: RClass = ruby.exception_standard_error().as_r_class();
    let err = module.define_class("Error", base)?;
    for name in [
        "ParseError",
        "MapNotFoundError",
        "DependencyCycleError",
        "UnsupportedError",
        "MapLogicError",
        "ModelError",
        "IoError",
    ] {
        module.define_class(name, err)?;
    }
    Ok(())
}
