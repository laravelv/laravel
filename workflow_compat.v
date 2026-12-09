module laravel

import laravelv.workflows

// Compatibility layer for the workflows split: laravelv.workflows is the
// canonical implementation. The alias keeps laravel.Workflow working.

// Workflow is the canonical durable workflow from laravelv.workflows.
pub type Workflow = workflows.Workflow

// new_workflow creates a workflow bound to its JSON file.
pub fn new_workflow(id string) Workflow {
	return workflows.new_workflow(id)
}
