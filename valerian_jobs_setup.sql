-- ============================================================
-- plt_departments - server jobs already present on the
-- "valerian" database (from phpMyAdmin screenshot).
--
-- This file is IDEMPOTENT: run it as many times as you like.
--  * jobs rows are inserted/updated to match the list below.
--  * job_grades rows use INSERT IGNORE, so your existing grades
--    and salaries are never overwritten. A grade 0 is only added
--    for a job that has no grade 0 at all yet.
--
-- How to use:
--  1. Open your ESX database in phpMyAdmin (the one with the
--     `jobs` table - database "valerian" in the screenshot).
--  2. Go to SQL tab, paste this whole file, click Go.
--  3. Restart the server (ESX reads jobs at startup).
--  4. In-game: /managedepts (gamemaster) -> JOBS tab.
--     Bind these jobs as departments so their members get the
--     F6 menu:  police, offpolice, offsheriff, ambulance
--     (ambulance gets the medical revive/heal menu).
-- ============================================================

-- ------------------------------------------------------------
-- jobs (name, label, type, whitelisted) - exactly as in the
-- screenshot of the live server.
-- ------------------------------------------------------------
INSERT INTO `jobs` (`name`, `label`, `type`, `whitelisted`) VALUES
    ('ambulance',   'EMS',         'ems',      0),
    ('banker',      'Banker',      'civ',      0),
    ('cardealer',   'Cardealer',   'civ',      0),
    ('fisherman',   'Fisherman',   'civ',      0),
    ('fueler',      'Fueler',      'civ',      0),
    ('lumberjack',  'Lumberjack',  'civ',      0),
    ('mechanic',    'Mechanic',    'mechanic', 0),
    ('miner',       'Miner',       'civ',      0),
    ('offpolice',   'LSPD',        'civ',      1),
    ('offsheriff',  'Sheriff',     'civ',      1),
    ('police',      'LSPD',        'leo',      0),
    ('reporter',    'Reporter',    'civ',      0),
    ('slaughterer', 'Butcher',     'civ',      0),
    ('tailor',      'Tailor',      'civ',      0),
    ('taxi',        'Taxi',        'civ',      0),
    ('unemployed',  'Unemployed',  'civ',      0)
ON DUPLICATE KEY UPDATE
    `label` = VALUES(`label`),
    `type` = VALUES(`type`),
    `whitelisted` = VALUES(`whitelisted`);

-- ------------------------------------------------------------
-- Safety net: a grade 0 for every job that does not have one
-- yet (INSERT IGNORE - existing grades/salaries are kept).
-- Edit the salary values if you want different starting pay.
-- ------------------------------------------------------------
INSERT IGNORE INTO `job_grades` (`job_name`, `grade`, `name`, `label`, `salary`, `skin_male`, `skin_female`) VALUES
    ('ambulance',   0, 'recruit',    'Recruit',    0, '{}', '{}'),
    ('banker',      0, 'employee',   'Employee',   0, '{}', '{}'),
    ('cardealer',   0, 'employee',   'Employee',   0, '{}', '{}'),
    ('fisherman',   0, 'employee',   'Employee',   0, '{}', '{}'),
    ('fueler',      0, 'employee',   'Employee',   0, '{}', '{}'),
    ('lumberjack',  0, 'employee',   'Employee',   0, '{}', '{}'),
    ('mechanic',    0, 'recruit',    'Recruit',    0, '{}', '{}'),
    ('miner',       0, 'employee',   'Employee',   0, '{}', '{}'),
    ('offpolice',   0, 'recruit',    'Recruit',    0, '{}', '{}'),
    ('offsheriff',  0, 'recruit',    'Recruit',    0, '{}', '{}'),
    ('police',      0, 'recruit',    'Recruit',    0, '{}', '{}'),
    ('reporter',    0, 'employee',   'Employee',   0, '{}', '{}'),
    ('slaughterer', 0, 'employee',   'Employee',   0, '{}', '{}'),
    ('tailor',      0, 'employee',   'Employee',   0, '{}', '{}'),
    ('taxi',        0, 'employee',   'Employee',   0, '{}', '{}'),
    ('unemployed',  0, 'unemployed', 'Unemployed', 0, '{}', '{}');
