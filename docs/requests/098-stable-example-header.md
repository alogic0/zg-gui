# Stable example navigation

## Capability

Visitors switching between examples should find the brand, links and theme
control in the same place. Navigation must be available while a module loads
and if startup fails. Make the optional diagram gallery and the manifest
startup example discoverable on builds that include them.

## Ownership and limits

The example build owns the list of destinations, relative links and current
page marker. Each document gets a static header outside its app mount.
Shared CSS owns responsive layout. Browser storage and color preferences
stay local to the examples. Text scaling in one example affects only that
example. No public framework or consumer routing API changes are needed.

## Acceptance

- Check the brand, each destination and theme button on wide and narrow
  viewports across all published pages. Keep positions and sizes stable as
  the active destination and theme change, with no horizontal overflow.
- Page links work under a project subpath and mark exactly one current page.
- Keep keyboard focus visible and preserve the theme across navigation.
  Storage failures must leave the controls usable.
- Exercise the examples and shared controls with a real browser, including
  loading the manifest startup example and changing the workspace text size.
