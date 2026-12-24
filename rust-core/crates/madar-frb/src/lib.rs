//! FRB binding surface for the Flutter app. Thin by construction: every method
//! delegates to [`madar_core::MadarCore`]; types are mirrored, never redefined
//! with different semantics. No business logic lives here.
pub mod api;
#[cfg(not(feature = "edition"))]
mod frb_generated;
/// The same bindings, with only the functions `edition.txt` lists.
#[cfg(feature = "edition")]
#[allow(warnings, clippy::all)]
mod frb_generated {
    include!(concat!(env!("OUT_DIR"), "/frb_generated.rs"));
}
