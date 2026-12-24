# frozen_string_literal: true

# One-off patch script for the vendored magnus 0.9.4 (Ruby 4.1 rb_len_t on
# Windows): the record of exactly what differs from the crates.io source.
# Applies to a pristine copy of the crate's src/; run from anywhere.
root = File.expand_path("src", __dir__)

# line => substitution applied to that line (first c_long on the line)
sites = {
  "debug.rs" => [936, 945, 955, 963, 978],
  "r_array.rs" => [76, 142, 485, 606, 904, 956, 1018, 1282, 1322, 1426, 1427],
  "r_hash.rs" => [132, 402],
  "r_regexp.rs" => [52],
  "r_string.rs" => [66, 92, 120, 152, 163, 186, 236, 301, 855, 1512, 1610, 1611, 1683, 1775, 1863],
  "value.rs" => [2954, 3187, 3213],
  "range.rs" => [241, 242, 248]
}
# the first `use crate::{` line: `use crate::rb_len_t;` goes right before it
use_before = { "debug.rs" => 47, "r_array.rs" => 20, "r_hash.rs" => 20, "r_regexp.rs" => 12,
               "r_string.rs" => 25, "value.rs" => 37, "range.rs" => 11 }
imports = {
  "debug.rs" => [8, "    ffi::{c_int, c_void},"],
  "r_array.rs" => [3, "use std::{cmp::Ordering, convert::Infallible, fmt, marker::PhantomData, slice};"],
  "r_hash.rs" => [6, "    ffi::c_int,"],
  "r_regexp.rs" => [4, "    ffi::{c_char, c_int, c_uint},"],
  "range.rs" => [4, "    ffi::c_int,"]
}

sites.each do |file, lines|
  path = File.join(root, file)
  src = File.readlines(path)
  lines.each do |n|
    line = src[n - 1]
    if file == "r_string.rs" && n == 163
      src[n - 1] = line.sub("rb_utf8_str_new_static(ptr, len)", "rb_utf8_str_new_static(ptr, len as rb_len_t)")
    else
      src[n - 1] = line.sub("c_long", "rb_len_t")
    end
    raise "#{file}:#{n} unchanged" if src[n - 1] == line
  end
  if (imp = imports[file])
    n, text = imp
    raise "#{file}:#{n} import mismatch: #{src[n - 1].inspect}" unless src[n - 1].include?("c_long")
    src[n - 1] = "#{text}\n"
  end
  src.insert(use_before[file] - 1, "use crate::rb_len_t;\n")
  File.write(path, src.join)
  puts "patched #{file}"
end

File.write(File.join(root, "rb_len.rs"), <<~RUST)
  // Ruby 4.1 widened the C API's length/index arguments from `long` to
  // `rb_len_t` (int64_t where `long` is 32-bit, i.e. Windows). rb-sys's
  // bindings expose the type only for Ruby >= 4.1; everywhere else it is
  // `long`, so this alias is a no-op on Ruby <= 4.0 and on LP64 platforms.
  #[cfg(ruby_gte_4_1)]
  pub(crate) use rb_sys::rb_len_t;

  #[cfg(not(ruby_gte_4_1))]
  pub(crate) type rb_len_t = ::std::os::raw::c_long;
RUST

lib = File.join(root, "lib.rs")
src = File.readlines(lib)
raise "lib.rs mod macros line moved" unless src[1802] == "mod macros;\n"
src.insert(1803, "mod rb_len;\npub(crate) use rb_len::rb_len_t;\n")
File.write(lib, src.join)
puts "patched lib.rs"
