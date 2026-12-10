module laravel

import net.http
import veb
import x.json2

// API response envelopes: every JSON endpoint returns the same shapes so
// frontend clients and OpenAPI docs stay predictable without Inertia:
//
// ```v
// return laravel.api_ok(mut ctx, {'id': json2.Any(7)})
// return laravel.api_paged(mut ctx, rows, page, per_page, total)
// return laravel.api_validation_failed(mut ctx, {'email': 'must be valid'})
// ```
//
// Bodies are `x.json2`-encoded (arbitrary nesting via `json2.Any`); status
// codes follow the HTTP conventions (200/201/422/401/403/404).

// api_json sends a pre-encoded JSON body with an explicit status.
pub fn api_json(mut ctx Context, status http.Status, body string) veb.Result {
	ctx.res.set_status(status)
	return ctx.send_response_to_client('application/json', body)
}

// api_data wraps one object: `{"data": ...}` (200).
pub fn api_data(mut ctx Context, data map[string]json2.Any) veb.Result {
	return api_json(mut ctx, .ok, json2.encode({
		'data': json2.Any(data)
	}, json2.EncoderOptions{}))
}

// api_created wraps one object with 201.
pub fn api_created(mut ctx Context, data map[string]json2.Any) veb.Result {
	return api_json(mut ctx, .created, json2.encode({
		'data': json2.Any(data)
	}, json2.EncoderOptions{}))
}

// api_list wraps an array: `{"data": [...], "meta": {"total": n}}` (200).
pub fn api_list(mut ctx Context, items []json2.Any, total int) veb.Result {
	return api_json(mut ctx, .ok, json2.encode({
		'data': json2.Any(items)
		'meta': json2.Any({
			'total': json2.Any(total)
		})
	}, json2.EncoderOptions{}))
}

// api_paged wraps a page: `{"data": [...], "meta": {page, per_page, total,
// total_pages}}` (200). Pair with `paginate` for in-memory sets or SQL
// `LIMIT/OFFSET` for large tables.
pub fn api_paged[T](mut ctx Context, items []T, page int, per_page int, total int) veb.Result {
	enc := json2.encode(items, json2.EncoderOptions{})
	p := if page < 1 { 1 } else { page }
	pp := if per_page < 1 { 15 } else { per_page }
	tp := if pp <= 0 { 0 } else { (total + pp - 1) / pp }
	body := '{"data":${enc},"meta":{"page":${p},"per_page":${pp},"total":${total},"total_pages":${tp}}}'
	return api_json(mut ctx, .ok, body)
}

// api_error renders `{"error": {"message", "code"}}` with a status.
pub fn api_error(mut ctx Context, status http.Status, message string, code string) veb.Result {
	return api_json(mut ctx, status, json2.encode({
		'error': json2.Any({
			'message': json2.Any(message)
			'code':    json2.Any(code)
		})
	}, json2.EncoderOptions{}))
}

// api_validation_failed renders `{"errors": {...}}` with 422.
pub fn api_validation_failed(mut ctx Context, errors map[string]string) veb.Result {
	mut err_any := map[string]json2.Any{}
	for k, v in errors {
		err_any[k] = json2.Any(v)
	}
	return api_json(mut ctx, .unprocessable_entity, json2.encode({
		'errors': json2.Any(err_any)
	}, json2.EncoderOptions{}))
}

// api_unauthorized renders 401; api_forbidden 403; api_not_found 404.
pub fn api_unauthorized(mut ctx Context, message string) veb.Result {
	return api_error(mut ctx, .unauthorized, message, 'unauthorized')
}

// api_forbidden renders 403.
pub fn api_forbidden(mut ctx Context, message string) veb.Result {
	return api_error(mut ctx, .forbidden, message, 'forbidden')
}

// api_not_found renders 404.
pub fn api_not_found(mut ctx Context, message string) veb.Result {
	return api_error(mut ctx, .not_found, message, 'not_found')
}

// validation_errors converts a validator failure message into the
// `field: message` map shape used by `api_validation_failed`. The built-in
// `Validator.validate` returns the first failure as one error string
// (`validation: <field> <reason>`); this parser recovers the field so API
// clients still get a structured body.
pub fn validation_errors(err_msg string) map[string]string {
	rest := err_msg.all_after('validation: ')
	field := rest.all_before(' ')
	if field == '' || rest == '' {
		return {
			'_': err_msg
		}
	}
	return {
		field: rest.all_after(' ').trim_space()
	}
}
