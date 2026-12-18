Tasks should be able to have any properties updates.

Updating should behave like a PATCH request. Command should just specify what needs to change. 
The `author` of the task should stay consistent.

----
MOVED TO TASKR-7

Old versions of a task should be added into a `{scope}/{id}/versions/` folder.
Version folder should have tasks with an incrementing version (`v1.json`, `v2.json`, etc.)

Non original versions of a task should get a `last_updated` object that has both a `at` (timestamp) and `by` (who did it) when being the root task.

The `versions/` folder of a task should contain additionally a `depcrecated` object that has both a `at` (timestamp) and `by` (who did it) when being moved. This should match up exactly with the `last_updated` from above