// ============================================================
// Server Jobs manager (JOBS tab inside /managedepts)
// Lists the framework jobs that exist on the server (ESX:
// jobs + job_grades tables) and lets an authorized admin
// create / edit / delete jobs and grades, and bind a job as a
// plt department. All writes go through the server callback
// in server/job_manager.lua, which enforces authorization.
// ============================================================

window.serverJobs = [];
window.selectedServerJob = null;
window.serverJobsLoaded = false;

function jobEsc(value) {
    return String(value == null ? '' : value)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#39;');
}

function showJobMessage(text, isOk) {
    const el = document.getElementById('job-message');
    if (!el) return;
    el.textContent = text || '';
    el.classList.toggle('hidden', !text);
    el.classList.toggle('job-msg-ok', !!isOk);
    el.classList.toggle('job-msg-error', !isOk);
}

function jobNuiFetch(callbackName, body) {
    return fetch(`https://${GetParentResourceName()}/${callbackName}`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body || {})
    }).then(resp => resp.json());
}

function handleJobResponse(resp, successText, afterSuccess) {
    if (resp && resp.ok) {
        let msg = successText || 'Saved.';
        if (resp.restartRequired) {
            msg += ' Saved to the database - if the change does not appear in-game right away, restart es_extended (or the server).';
        }
        showJobMessage(msg, true);
        if (Array.isArray(resp.jobs)) {
            window.serverJobs = resp.jobs;
            window.serverJobsLoaded = true;
            const searchEl = document.getElementById('job-search');
            renderJobsList(searchEl ? searchEl.value : '');
            if (window.selectedServerJob) {
                const refreshed = window.serverJobs.find(j => j.name === window.selectedServerJob.name);
                if (refreshed) {
                    window.selectedServerJob = refreshed;
                    fillJobEditor(refreshed);
                }
            }
        } else {
            fetchServerJobs();
        }
        if (typeof afterSuccess === 'function') afterSuccess(resp);
        return true;
    }

    const text = (resp && (resp.message || resp.error)) || 'Something went wrong. Check the server console.';
    showJobMessage(text, false);
    return false;
}

function fetchServerJobs() {
    const list = document.getElementById('jobs-list');
    if (list) list.innerHTML = '<div class="job-loading">Loading server jobs...</div>';
    return jobNuiFetch('getServerJobs', {})
        .then(resp => {
            if (resp && resp.ok && Array.isArray(resp.jobs)) {
                window.serverJobs = resp.jobs;
                window.serverJobsLoaded = true;
                showJobMessage('', true);
                const searchEl = document.getElementById('job-search');
                renderJobsList(searchEl ? searchEl.value : '');
                if (window.selectedServerJob) {
                    const found = window.serverJobs.find(j => j.name === window.selectedServerJob.name);
                    window.selectedServerJob = found || null;
                    if (found) fillJobEditor(found);
                    else showJobEditorEmpty();
                }
            } else {
                const text = (resp && (resp.message || resp.error)) || 'Could not load server jobs.';
                showJobMessage(text, false);
                if (list) list.innerHTML = '<div class="job-loading job-msg-error">' + jobEsc(text) + '</div>';
            }
        })
        .catch(() => {
            showJobMessage('Could not talk to the server. Is the resource running?', false);
        });
}

function renderJobsList(filter) {
    const list = document.getElementById('jobs-list');
    if (!list) return;

    const needle = String(filter || '').trim().toLowerCase();
    const jobs = (window.serverJobs || []).filter(job => {
        if (!needle) return true;
        return job.name.toLowerCase().includes(needle)
            || String(job.label || '').toLowerCase().includes(needle)
            || String(job.type || '').toLowerCase().includes(needle);
    });

    if (!window.serverJobsLoaded) {
        list.innerHTML = '<div class="job-loading">Loading server jobs...</div>';
        return;
    }

    if (jobs.length === 0) {
        list.innerHTML = '<div class="job-loading">No jobs found.</div>';
        return;
    }

    list.innerHTML = jobs.map(job => {
        const selected = window.selectedServerJob && window.selectedServerJob.name === job.name;
        const badges = [];
        badges.push('<span class="job-badge job-badge-type">' + jobEsc(job.type || 'civ') + '</span>');
        if (job.isDepartment) {
            badges.push('<span class="job-badge job-badge-dept">DEPT: ' + jobEsc(job.deptId || '') + '</span>');
        } else {
            badges.push('<span class="job-badge job-badge-nodept">NOT A DEPT</span>');
        }
        if (job.whitelisted) {
            badges.push('<span class="job-badge job-badge-wl"><i class="fas fa-lock"></i> WHITELISTED</span>');
        }
        return '<div class="job-item' + (selected ? ' selected' : '') + '" data-job="' + jobEsc(job.name) + '">'
            + '<div class="job-item-head"><span class="job-item-name">' + jobEsc(job.name) + '</span>'
            + '<span class="job-item-label">' + jobEsc(job.label || '') + '</span></div>'
            + '<div class="job-item-badges">' + badges.join('')
            + '<span class="job-badge"><i class="fas fa-layer-group"></i> ' + (job.grades ? job.grades.length : 0) + ' grades</span>'
            + '<span class="job-badge"><i class="fas fa-users"></i> ' + (job.memberCount || 0) + '</span>'
            + '</div></div>';
    }).join('');

    list.querySelectorAll('.job-item').forEach(item => {
        item.addEventListener('click', () => {
            const job = window.serverJobs.find(j => j.name === item.getAttribute('data-job'));
            if (job) selectServerJob(job);
        });
    });
}

function showJobEditorEmpty() {
    const empty = document.getElementById('job-empty');
    const form = document.getElementById('job-form');
    const createForm = document.getElementById('job-create-form');
    if (empty) empty.classList.remove('hidden');
    if (form) form.classList.add('hidden');
    if (createForm) createForm.classList.add('hidden');
}

function selectServerJob(job) {
    window.selectedServerJob = job;
    const searchEl = document.getElementById('job-search');
    renderJobsList(searchEl ? searchEl.value : '');
    fillJobEditor(job);
    showJobMessage('', true);
}

function gradeRowHtml(grade, isNew) {
    const g = grade || { grade: '', name: '', label: '', salary: 0 };
    const levelAttr = isNew ? '' : 'readonly title="Grade level cannot be changed. Delete and re-add to change it."';
    return '<tr class="job-grade-row" data-grade="' + jobEsc(g.grade) + '" data-new="' + (isNew ? '1' : '0') + '">'
        + '<td><input type="number" class="job-grade-level" value="' + jobEsc(g.grade) + '" min="0" step="1" ' + levelAttr + '></td>'
        + '<td><input type="text" class="job-grade-name" value="' + jobEsc(g.name) + '" placeholder="recruit"></td>'
        + '<td><input type="text" class="job-grade-label" value="' + jobEsc(g.label) + '" placeholder="Recruit"></td>'
        + '<td><input type="number" class="job-grade-salary" value="' + jobEsc(g.salary) + '" min="0" step="1"></td>'
        + '<td class="job-grade-actions">'
        + '<button type="button" class="job-mini-btn job-grade-save"><i class="fas fa-check"></i> Save</button>'
        + (isNew ? '' : '<button type="button" class="job-mini-btn job-danger job-grade-delete"><i class="fas fa-trash"></i></button>')
        + '</td></tr>';
}

function readGradeRow(row) {
    return {
        grade: parseInt(row.querySelector('.job-grade-level').value, 10),
        name: row.querySelector('.job-grade-name').value.trim(),
        label: row.querySelector('.job-grade-label').value.trim(),
        salary: parseInt(row.querySelector('.job-grade-salary').value, 10) || 0
    };
}

function bindGradeRowEvents(row, jobName) {
    const saveBtn = row.querySelector('.job-grade-save');
    if (saveBtn) {
        saveBtn.addEventListener('click', () => {
            const grade = readGradeRow(row);
            if (isNaN(grade.grade)) {
                showJobMessage('Grade level is required.', false);
                return;
            }
            jobNuiFetch('serverJobAction', {
                action: 'upsertGrade',
                job: { name: jobName },
                grade: grade
            }).then(resp => handleJobResponse(resp, 'Grade ' + grade.grade + ' of "' + jobName + '" saved.'));
        });
    }

    const deleteBtn = row.querySelector('.job-grade-delete');
    if (deleteBtn) {
        deleteBtn.addEventListener('click', () => {
            if (deleteBtn.dataset.confirm !== '1') {
                deleteBtn.dataset.confirm = '1';
                deleteBtn.innerHTML = '<i class="fas fa-exclamation-triangle"></i> Sure?';
                setTimeout(() => {
                    deleteBtn.dataset.confirm = '';
                    deleteBtn.innerHTML = '<i class="fas fa-trash"></i>';
                }, 3000);
                return;
            }
            const grade = readGradeRow(row);
            jobNuiFetch('serverJobAction', {
                action: 'deleteGrade',
                job: { name: jobName },
                grade: grade.grade
            }).then(resp => handleJobResponse(resp, 'Grade ' + grade.grade + ' deleted from "' + jobName + '".'));
        });
    }
}

function fillJobEditor(job) {
    const empty = document.getElementById('job-empty');
    const form = document.getElementById('job-form');
    const createForm = document.getElementById('job-create-form');
    if (!form) return;

    if (empty) empty.classList.add('hidden');
    if (createForm) createForm.classList.add('hidden');
    form.classList.remove('hidden');

    document.getElementById('job-form-title').textContent = 'Edit job: ' + job.name;
    const nameInput = document.getElementById('job-name');
    nameInput.value = job.name;
    nameInput.readOnly = true;
    document.getElementById('job-label').value = job.label || '';
    document.getElementById('job-type').value = job.type || 'civ';
    document.getElementById('job-whitelisted').checked = !!job.whitelisted;

    const status = document.getElementById('job-dept-status');
    const bindBtn = document.getElementById('job-bind-btn');
    const unbindBtn = document.getElementById('job-unbind-btn');
    if (job.isDepartment) {
        status.innerHTML = '<span class="job-badge job-badge-dept">DEPARTMENT</span> Bound department node: <b>' + jobEsc(job.deptId || '') + '</b> - members of this job get the F6 menu.';
        bindBtn.classList.add('hidden');
        unbindBtn.classList.remove('hidden');
    } else {
        status.innerHTML = '<span class="job-badge job-badge-nodept">NOT A DEPARTMENT</span> Members of this job do <b>not</b> get the F6 menu yet.';
        bindBtn.classList.remove('hidden');
        unbindBtn.classList.add('hidden');
    }

    const body = document.getElementById('job-grades-body');
    const grades = (job.grades || []).slice().sort((a, b) => a.grade - b.grade);
    body.innerHTML = grades.length > 0
        ? grades.map(g => gradeRowHtml(g, false)).join('')
        : '<tr><td colspan="5" class="job-loading">No grades yet - add one below.</td></tr>';
    body.querySelectorAll('.job-grade-row').forEach(row => bindGradeRowEvents(row, job.name));

    const deleteBtn = document.getElementById('job-delete-btn');
    deleteBtn.dataset.confirm = '';
    deleteBtn.innerHTML = '<i class="fas fa-trash"></i> Delete Job';
}

function openCreateJobForm() {
    const empty = document.getElementById('job-empty');
    const form = document.getElementById('job-form');
    const createForm = document.getElementById('job-create-form');
    window.selectedServerJob = null;
    const searchEl = document.getElementById('job-search');
    renderJobsList(searchEl ? searchEl.value : '');

    if (empty) empty.classList.add('hidden');
    if (form) form.classList.add('hidden');
    if (createForm) createForm.classList.remove('hidden');

    document.getElementById('job-create-name').value = '';
    document.getElementById('job-create-label').value = '';
    document.getElementById('job-create-type').value = 'civ';
    document.getElementById('job-create-whitelisted').checked = false;
    document.getElementById('job-create-bind').checked = false;

    const body = document.getElementById('job-create-grades-body');
    body.innerHTML = gradeRowHtml({ grade: 0, name: '', label: '', salary: 0 }, true);
    stripCreateRowActions(body);
    showJobMessage('', true);
}

function stripCreateRowActions(scope) {
    // Rows in the create form are collected on submit - no per-row buttons.
    (scope || document).querySelectorAll('.job-grade-row .job-grade-actions').forEach(cell => {
        cell.innerHTML = '';
    });
}

function initJobsTab() {
    const searchEl = document.getElementById('job-search');
    if (searchEl) {
        searchEl.addEventListener('input', () => renderJobsList(searchEl.value));
    }

    const refreshBtn = document.getElementById('job-refresh-btn');
    if (refreshBtn) refreshBtn.addEventListener('click', fetchServerJobs);

    const newBtn = document.getElementById('job-new-btn');
    if (newBtn) newBtn.addEventListener('click', openCreateJobForm);

    const saveBtn = document.getElementById('job-save-btn');
    if (saveBtn) {
        saveBtn.addEventListener('click', () => {
            if (!window.selectedServerJob) return;
            jobNuiFetch('serverJobAction', {
                action: 'updateJob',
                job: {
                    name: window.selectedServerJob.name,
                    label: document.getElementById('job-label').value.trim(),
                    type: document.getElementById('job-type').value.trim(),
                    whitelisted: document.getElementById('job-whitelisted').checked
                }
            }).then(resp => handleJobResponse(resp, 'Job "' + window.selectedServerJob.name + '" updated.'));
        });
    }

    const deleteBtn = document.getElementById('job-delete-btn');
    if (deleteBtn) {
        deleteBtn.addEventListener('click', () => {
            if (!window.selectedServerJob) return;
            if (deleteBtn.dataset.confirm !== '1') {
                deleteBtn.dataset.confirm = '1';
                deleteBtn.innerHTML = '<i class="fas fa-exclamation-triangle"></i> Click again to DELETE this job forever';
                setTimeout(() => {
                    deleteBtn.dataset.confirm = '';
                    deleteBtn.innerHTML = '<i class="fas fa-trash"></i> Delete Job';
                }, 4000);
                return;
            }
            const name = window.selectedServerJob.name;
            jobNuiFetch('serverJobAction', { action: 'deleteJob', name: name })
                .then(resp => {
                    const ok = handleJobResponse(resp, 'Job "' + name + '" deleted.');
                    if (ok) {
                        window.selectedServerJob = null;
                        showJobEditorEmpty();
                    }
                });
        });
    }

    const bindBtn = document.getElementById('job-bind-btn');
    if (bindBtn) {
        bindBtn.addEventListener('click', () => {
            if (!window.selectedServerJob) return;
            const name = window.selectedServerJob.name;
            jobNuiFetch('serverJobAction', { action: 'bindDepartment', name: name })
                .then(resp => handleJobResponse(resp,
                    'Bound "' + name + '" as department' + (resp && resp.deptId ? ' (' + resp.deptId + ')' : '') + '! Close and reopen /managedepts to see the new department node on the canvas.',
                    () => {
                        const found = (window.serverJobs || []).find(j => j.name === name);
                        if (found) selectServerJob(found);
                    }));
        });
    }

    const unbindBtn = document.getElementById('job-unbind-btn');
    if (unbindBtn) {
        unbindBtn.addEventListener('click', () => {
            if (!window.selectedServerJob) return;
            if (unbindBtn.dataset.confirm !== '1') {
                unbindBtn.dataset.confirm = '1';
                unbindBtn.innerHTML = '<i class="fas fa-exclamation-triangle"></i> Click again to unbind';
                setTimeout(() => {
                    unbindBtn.dataset.confirm = '';
                    unbindBtn.innerHTML = '<i class="fas fa-unlink"></i> Unbind Department';
                }, 4000);
                return;
            }
            const name = window.selectedServerJob.name;
            jobNuiFetch('serverJobAction', { action: 'unbindDepartment', name: name })
                .then(resp => handleJobResponse(resp, 'Department binding removed from "' + name + '". Its members lose department access.'));
        });
    }

    const addGradeBtn = document.getElementById('job-add-grade-btn');
    if (addGradeBtn) {
        addGradeBtn.addEventListener('click', () => {
            if (!window.selectedServerJob) return;
            const grades = window.selectedServerJob.grades || [];
            const nextLevel = grades.length > 0 ? Math.max.apply(null, grades.map(g => g.grade)) + 1 : 0;
            const body = document.getElementById('job-grades-body');
            const wrapper = document.createElement('tbody');
            wrapper.innerHTML = gradeRowHtml({ grade: nextLevel, name: '', label: '', salary: 0 }, true);
            const row = wrapper.firstElementChild;
            body.appendChild(row);
            // New local rows save via the same upsert endpoint.
            const saveBtnRow = row.querySelector('.job-grade-save');
            if (saveBtnRow) {
                saveBtnRow.addEventListener('click', () => {
                    const grade = readGradeRow(row);
                    if (isNaN(grade.grade)) {
                        showJobMessage('Grade level is required.', false);
                        return;
                    }
                    jobNuiFetch('serverJobAction', {
                        action: 'upsertGrade',
                        job: { name: window.selectedServerJob.name },
                        grade: grade
                    }).then(resp => handleJobResponse(resp, 'Grade ' + grade.grade + ' added to "' + window.selectedServerJob.name + '".'));
                });
            }
        });
    }

    const createAddGradeBtn = document.getElementById('job-create-add-grade-btn');
    if (createAddGradeBtn) {
        createAddGradeBtn.addEventListener('click', () => {
            const body = document.getElementById('job-create-grades-body');
            const rows = body.querySelectorAll('.job-grade-row');
            let nextLevel = rows.length;
            rows.forEach(row => {
                const v = parseInt(row.querySelector('.job-grade-level').value, 10);
                if (!isNaN(v) && v >= nextLevel) nextLevel = v + 1;
            });
            const wrapper = document.createElement('tbody');
            wrapper.innerHTML = gradeRowHtml({ grade: nextLevel, name: '', label: '', salary: 0 }, true);
            const newRow = wrapper.firstElementChild;
            stripCreateRowActions(newRow.parentNode || newRow);
            if (newRow.querySelector('.job-grade-actions')) newRow.querySelector('.job-grade-actions').innerHTML = '';
            body.appendChild(newRow);
        });
    }

    const createCancelBtn = document.getElementById('job-create-cancel-btn');
    if (createCancelBtn) {
        createCancelBtn.addEventListener('click', showJobEditorEmpty);
    }

    const createBtn = document.getElementById('job-create-btn');
    if (createBtn) {
        createBtn.addEventListener('click', () => {
            const rows = document.querySelectorAll('#job-create-grades-body .job-grade-row');
            const grades = [];
            rows.forEach(row => {
                const grade = readGradeRow(row);
                if (!isNaN(grade.grade) || grade.name || grade.label) {
                    grades.push(grade);
                }
            });
            jobNuiFetch('serverJobAction', {
                action: 'createJob',
                bindDepartment: document.getElementById('job-create-bind').checked,
                job: {
                    name: document.getElementById('job-create-name').value.trim(),
                    label: document.getElementById('job-create-label').value.trim(),
                    type: document.getElementById('job-create-type').value.trim(),
                    whitelisted: document.getElementById('job-create-whitelisted').checked,
                    grades: grades
                }
            }).then(resp => {
                const ok = handleJobResponse(resp, 'Job created successfully.');
                if (ok && resp.createdJob) {
                    const found = (window.serverJobs || []).find(j => j.name === resp.createdJob);
                    if (found) selectServerJob(found);
                    else showJobEditorEmpty();
                }
            });
        });
    }
}

window.openJobsTab = function() {
    fetchServerJobs();
};

document.addEventListener('DOMContentLoaded', initJobsTab);
