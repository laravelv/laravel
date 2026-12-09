---
title: Inertia
description: Inertia.js pages with server-side props from Laravel V handlers.
---

# Inertia

Serve single-page-app experiences from server-side handlers. The handler
returns an `InertiaPage` naming a React/Vue/Svelte component plus its
props; non-Inertia clients receive the same payload as JSON (which is
what feature tests assert on).

## Returning a Page

```v
pub fn show(mut ctx laravel.Context) veb.Result {
    return laravel.inertia_response(mut ctx, 'Welcome', {
        'name': 'Laravel V'
    }, ctx.req.url)
}
```

## Pages

Components live in `resources/js/pages/` (`Welcome.tsx` ships as the
starter). Keep props flat and serializable; assemble shared props (app
name, flash status) per request at the call site.

```tsx
export default function Welcome({ name }: { name: string }) {
  return <main><h1>Welcome to {name}</h1></main>
}
```

## Forms

Post forms to `/api/*` routes with bearer tokens; validation errors keep
the stable `field reason` text format. See
[Tutorial: API + Auth](../tutorials/api-auth.md).

> **Status:** page payloads and versioning exist today; server-side
> rendering, deferred props, and live props follow the Inertia adapter as
> it grows. Check the [roadmap](https://github.com/laravelv/skeleton/blob/main/docs/roadmap.md)
> before promising SSR.

Next: [Vite](vite.md) · [Templates](templates.md) · [Testing](../digging-deeper/testing.md)
