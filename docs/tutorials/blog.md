---
title: Blog
description: Laravel V guide to Blog.
---

# Tutorial: Build a Blog in 30 Minutes

Routing, controllers, models, validation, and views — one feature at a time.

## 1. Scaffold (5 min)

```sh
v run . new blog && cd blog
v run . make:handler Post
v run . make:model Post
v run . make:seeder Posts
```

## 2. Model (5 min)

```v
module models

@[table: 'posts']
pub struct Post {
pub mut:
    id    int    @[primary; sql: serial]
    title string
    body  string
}
```

```sh
v run . migrate
```

## 3. Routes (5 min)

```v
pub fn web(mut r &laravel.Router, cfg &laravel.Config) {
    r.get_named('/posts', controllers.posts_index, 'posts.index')
    r.get_named('/posts/:id', controllers.posts_show, 'posts.show')
    r.post('/posts', controllers.posts_store)
}
```

## 4. Controller + Validation (10 min)

```v
pub fn posts_store(mut ctx laravel.Context) veb.Result {
    validator := ctx.validator()
    data := validator.validate({
        'title': ctx.req.data
    }, {
        'title': 'required|min:3|max:255'
    }) or {
        return ctx.text(err.msg())
    }
    mut orm := ctx.orm()
    title := (data['title'] or { '' }).replace("'", "''")
    // NOTE: stock V 0.5.3 instantiates each generic `sql` query once per
    // model type per binary, so the second persisted model is written with
    // exec_raw (Task keeps save[T]).
    orm.exec_raw("insert into posts (title, body) values ('${title}', '')") or {
        return ctx.server_error(err.msg())
    }
    return ctx.text('created')
}
```

## 5. View (5 min)

`resources/views/posts.html`:

```html
<h1>Posts</h1>
<p>{{ count }} published.</p>
```

```v
html := laravel.new_view().render('posts.html', {'count': '3'})
```

Verify: `v test tests/`, `v run . route:list`, open `http://localhost:8080/posts`.

Next: [Tutorial: API + Auth](api-auth.md) · [Routing](../the-basics/routing.md)
