// Ruby 4.1 widened the C API's length/index arguments from `long` to
// `rb_len_t` (int64_t where `long` is 32-bit, i.e. Windows). rb-sys's
// bindings expose the type only for Ruby >= 4.1; everywhere else it is
// `long`, so this alias is a no-op on Ruby <= 4.0 and on LP64 platforms.
#[cfg(ruby_gte_4_1)]
pub(crate) use rb_sys::rb_len_t;

#[cfg(not(ruby_gte_4_1))]
#[allow(non_camel_case_types)]
pub(crate) type rb_len_t = ::std::os::raw::c_long;
