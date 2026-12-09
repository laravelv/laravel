module laravel

// Transactions over the SQLite ORM connection.
//
// `transaction` runs `work` atomically: any `!` aborts the whole unit.
// Nesting uses SAVEPOINTs, so inner units can roll back without aborting
// the outer one:
//
// ```v
// mut orm := laravel.new_orm('app.db')!
// orm.transaction(fn (mut tx laravel.ORM) ! {
//     tx.exec_raw("INSERT INTO users (name) VALUES ('amina')")!
//     tx.transaction(fn (mut inner laravel.ORM) ! {
//         inner.exec_raw("INSERT INTO audit (msg) VALUES ('hi')")!
//     })!
// })!
// ```
//
// SQLite DDL is transactional, so schema changes inside `transaction` roll
// back too. One connection = one writer: concurrent writers serialize on
// the database lock (`BEGIN IMMEDIATE` fails fast instead of deadlocking).
pub fn (mut o ORM) transaction_depth() int {
	return o.tx_depth
}

// transaction runs work atomically (nested = savepoint).
pub fn (mut o ORM) transaction(work fn (mut ORM) !) ! {
	o.begin()!
	work(mut o) or {
		o.rollback() or {}
		return err
	}
	o.commit()!
}

// begin starts a unit (top-level BEGIN IMMEDIATE, nested SAVEPOINT).
pub fn (mut o ORM) begin() ! {
	if o.tx_depth == 0 {
		o.exec_raw('BEGIN IMMEDIATE')!
	} else {
		o.exec_raw('SAVEPOINT laravel_sp_${o.tx_depth}')!
	}
	o.tx_depth++
}

// commit ends the current unit (top-level COMMIT, nested RELEASE).
pub fn (mut o ORM) commit() ! {
	if o.tx_depth <= 0 {
		return error('orm: commit without transaction')
	}
	o.tx_depth--
	if o.tx_depth == 0 {
		o.exec_raw('COMMIT')!
	} else {
		o.exec_raw('RELEASE SAVEPOINT laravel_sp_${o.tx_depth}')!
	}
}

// rollback aborts the current unit (top-level ROLLBACK, nested rollback-to
// + release). The depth is always unwound, even when the SQL fails.
pub fn (mut o ORM) rollback() ! {
	if o.tx_depth <= 0 {
		return error('orm: rollback without transaction')
	}
	o.tx_depth--
	if o.tx_depth == 0 {
		o.exec_raw('ROLLBACK') or {}
	} else {
		o.exec_raw('ROLLBACK TO SAVEPOINT laravel_sp_${o.tx_depth}') or {}
		o.exec_raw('RELEASE SAVEPOINT laravel_sp_${o.tx_depth}') or {}
	}
}
