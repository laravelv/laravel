module laravel

import os
import veb
import x.json2

fn test_inertia_shared_flash_deferred() {
	mut shared := new_inertia_shared()
	shared.share('user', json2.Any('amina'))
	shared.share('locale', json2.Any('en'))
	mut s := new_session()
	flash(mut s, 'ok', 'saved')
	age_flash(mut s)
	base := inertia_page('Dash', {
		'rows': json2.Any(3)
		'user': json2.Any('overridden')
	}, '/dash').with_version('v1')
	merged := shared.merge(base).with_flash(s).with_deferred({
		'stats': ['rows']
	}).with_merge(['rows'])
	assert json2.encode(merged.props['user'] or { json2.Any('') }, json2.EncoderOptions{}) == '"overridden"'
	assert json2.encode(merged.props['locale'] or { json2.Any('') }, json2.EncoderOptions{}) == '"en"'
	flash_json := json2.encode(merged.props['flash'] or { json2.Any('') }, json2.EncoderOptions{})
	assert flash_json.contains('saved')
	assert (merged.deferred['stats'] or { []string{} }) == ['rows']
	assert merged.merge_props == ['rows']
	mut app := new_application()
	mut r := app.mut_router()
	r.get('/dash', fn (mut ctx Context) veb.Result {
		mut inner := new_inertia_shared()
		inner.share('user', json2.Any('amina'))
		page := inner.merge(inertia_probe_deferred(ctx.req.url)).with_version('v1')
		return inertia_render(mut ctx, page)
	})
	res := test_request_with_headers(app, 'GET', '/dash', '', {
		'X-Inertia':         'true'
		'X-Inertia-Version': 'v1'
	}) or { panic(err) }
	assert res.res.body.contains('deferredProps')
	assert res.res.body.contains('mergeProps')
	assert res.res.body.contains('"user":"overridden-user"')
	// Deferred re-request arrives as a partial: only the group keys return.
	part := test_request_with_headers(app, 'GET', '/dash', '', {
		'X-Inertia':                   'true'
		'X-Inertia-Version':           'v1'
		'X-Inertia-Partial-Data':      'rows'
		'X-Inertia-Partial-Component': 'Dash'
	}) or { panic(err) }
	assert part.res.body.contains('"rows":3')
	assert !part.res.body.contains('overridden-user')
}

fn inertia_probe_deferred(url string) InertiaPage {
	return inertia_page('Dash', {
		'rows': json2.Any(3)
		'user': json2.Any('overridden-user')
	}, url).with_version('v1').with_deferred({
		'stats': ['rows']
	}).with_merge(['rows'])
}

fn test_upload_storage() {
	mut f := new_filesystem(os.join_path(os.temp_dir(), 'laravel_v_upload_test'))
	os.rmdir_all(f.root) or {}
	key := store_upload(mut f, '../../evil.txt', 'x', 1024) or { panic(err) }
	assert !key.contains('..')
	assert (f.get(key) or { '' }) == 'x'
	mut big := false
	store_upload(mut f, 'a.bin', 'x'.repeat(2048), 1024) or { big = true }
	assert big
	mut bad := false
	store_upload(mut f, 'a?.txt', 'x', 1024) or { bad = true }
	assert bad
	assert (safe_upload_name('C:\\fakepath\\photo.png') or { '' }) == 'photo.png'
	mut empty := false
	safe_upload_name('..') or { empty = true }
	assert empty
	os.rmdir_all(f.root) or {}
}

fn test_method_override_routing() {
	mut app := new_application()
	mut r := app.mut_router()
	r.put('/thing', fn (mut ctx Context) veb.Result {
		return ctx.text('put-ok')
	})
	r.delete('/thing', fn (mut ctx Context) veb.Result {
		return ctx.text('delete-ok')
	})
	r.post('/thing', fn (mut ctx Context) veb.Result {
		return ctx.text('post-ok')
	})
	put_res := test_request(app, 'POST', '/thing', '_method=PUT&title=x') or { panic(err) }
	assert put_res.res.body == 'put-ok'
	del_res := test_request(app, 'POST', '/thing', '_method=DELETE') or { panic(err) }
	assert del_res.res.body == 'delete-ok'
	post_res := test_request(app, 'POST', '/thing', 'title=x') or { panic(err) }
	assert post_res.res.body == 'post-ok'
	evil := test_request(app, 'POST', '/thing', '_method=GET') or { panic(err) }
	assert evil.res.body == 'post-ok'
}
