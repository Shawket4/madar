//! FRB binding surface for Tayar, the riders' phone app. Thin by construction:
//! every method delegates to [`madar_core::tayar::Tayar`]; its types are
//! mirrored, never redefined.
//!
//! A SEPARATE bindings binary from the POS, dashboard and staff bridges. It is
//! the one on a rider's own phone, so it exposes what a rider needs and none of
//! the shop's surfaces.
pub mod api;
mod frb_generated;
