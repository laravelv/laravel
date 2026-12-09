module laravel

import laravelv.validation

// Compatibility layer for the validation split: laravelv.validation is
// canonical. The package no longer carries a container facade (that would
// make the framework's import a cycle); use `app_validator` in facades.v.

// Validator validates string maps against pipe rules.
pub type Validator = validation.Validator

// Validatable is implemented by models with domain invariants.
pub type Validatable = validation.Validatable

// RuleRegistry holds named custom rules.
pub type RuleRegistry = validation.RuleRegistry

// CustomRule is a named validation callback.
pub type CustomRule = fn (field string, value string, data map[string]string) ?string

// new_validator creates a validator.
pub fn new_validator() Validator {
	return validation.new_validator()
}

// new_rule_registry creates an empty custom-rule registry.
pub fn new_rule_registry() RuleRegistry {
	return validation.new_rule_registry()
}

// flatten_nested turns nested form data into dotted keys.
pub fn flatten_nested(data map[string]map[string]string) map[string]string {
	return validation.flatten_nested(data)
}
