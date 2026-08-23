# Moosh
What it is: A CLI (command-line interface) management tool designed for Moodle administrators and developers to perform common site tasks directly from the terminal.

**When used via the `moodle` utility, permission and cwd are already correclty hanlded for you.**

**This document list the raw moosh command, use it trough the provided utils `moodle moosh <name> -- <args...>`**

> **Note:** Moodle 5.2+ uses **moosh2**. The `moodle moosh` command switches the underlying binary automatically; the command syntax below stays the same.

This version is a compressed version of running `moosh` without arguments.
Moosh support the `--help` flasg (Es. `moosh mymoodle -- activity-add --help`)

## Global options
-v, --verbose: Be verbose.
-p, --moodle-path=: Moodle directory. | NEVER USE, ALREADY HANDLED
-u, --user=: Moodle user (default: ADMIN).
-n, --no-user-check: Don't check if Moodle data is owned by the script runner.
-l, --no-login: Do not log in as admin user.
-o, --options: Override $CFG settings in config.php (use null to set to null, unset to unset; can be used multiple times). Example: -o dataroot=/var/moodledata -o session_handler_class=unset -o reverseproxy=null
-t, --performance: Show performance info and timings.
-h, --help: Show global help.
--list-commands: Show all commands.

# Moosh Command List

## **1\. Activities & Modules**

> * **activity-add**: Adds an activity instance to a specified course/section.  
  * *Example:* moosh activity-add \-n "First Lesson" lesson 2  
> * **activity-config-set**: Updates a field in the activity module table ({$module}) for single or all module instances.  
  * *Example:* moosh activity-config-set activity 151 url name "Examinee handbook"  
> * **activity-delete**: Deletes an activity by its course module ID.  
  * *Example:* moosh activity-delete 2  
> * **activity-move**: Moves an activity module to the end of a section or relative to another activity.  
  * *Example:* moosh activity-move \-s 2 4576 4578  
> * **forum-newdiscussion**: Adds a new discussion topic to an existing forum.  
  * *Example:* moosh forum-newdiscussion \--subject "Welcome" \--message "Hello world" 3 7 2  
> * **module-config**: Gets or sets configuration key-value pairs for a specific module.  
  * *Example:* moosh module-config set dropbox dropbox\_secret 123  
> * **module-copy**: Copies an activity module from one course to another.  
  * *Example:* moosh module-copy \--name "Assignment 1" \--section 2 27 34  
> * **module-manage**: Enables (shows) or disables (hides) activity modules site-wide.  
  * *Example:* moosh module-manage hide scorm  
> * **module-reinstall**: Reinstalls a Moodle plugin, removing all related data and re-executing clean installation.  
  * *Example:* moosh module-reinstall mod\_book  
> * **random-label**: Inserts a label with random text into a course section.  
  * *Example:* moosh random-label 17

## **2\. Authentication, Users & Roles**

> * **admin-login**: Creates an admin session and returns the session cookie name and value.  
  * *Example:* moosh admin-login  
> * **audit-passwords**: Audits user password hashes against top 10,000 known weak passwords.  
  * *Example:* moosh audit-passwords \-r  
> * **auth-list**: Lists all available authentication plugins.  
  * *Example:* moosh auth-list  
> * **auth-manage**: Enables, disables, or changes priority order of authentication plugins.  
  * *Example:* moosh auth-manage disable db  
> * **dashboard-reset-all**: Resets custom dashboard layouts for all site users.  
  * *Example:* moosh dashboard-reset-all  
> * **role-create**: Creates a new system role with specified archetype and context levels.  
  * *Example:* moosh role-create \-d "Description" \-a student \-n "Role Name" newstudentrole  
> * **role-delete**: Deletes a role by ID or shortname.  
  * *Example:* moosh role-delete newstudentrole  
> * **role-export**: Exports role permissions and settings to XML format.  
  * *Example:* moosh role-export \-f target\_file.xml ROLENAME  
> * **role-import**: Imports or synchronizes role permissions from an XML file or standard input.  
  * *Example:* moosh role-import \-f source\_file.xml  
> * **role-list**: Outputs a table of all site roles (ID, shortname, name).  
  * *Example:* moosh role-list  
> * **role-reset**: Resets permissions of a given role using a text definition file.  
  * *Example:* moosh role-reset 1 definition\_file.txt  
> * **role-update-capability**: Modifies a capability permission for a role in a specific context.  
  * *Example:* moosh role-update-capability student mod/forumng:grade allow 1  
> * **role-update-contextlevel**: Enables or disables available context levels for a role.  
  * *Example:* moosh role-update-contextlevel student \-block-on  
> * **user-assign-system-role**: Assigns a system-level role to a target user.  
  * *Example:* moosh user-assign-system-role testuser manager  
> * **user-create**: Creates one or multiple Moodle user accounts.  
  * *Example:* moosh user-create \--password pass \--email user@example.com testuser  
> * **user-delete**: Deletes user accounts by username.  
  * *Example:* moosh user-delete testuser1 testuser2  
> * **user-export**: Exports data for a given username to CSV format.  
  * *Example:* moosh user-export testuser  
> * **user-getidbyname**: *(Deprecated)* Use user-list instead.  
> * **user-import-pictures**: Recursively imports user profile pictures mapping filenames to ID, idnumber, or username.  
  * *Example:* moosh user-import-pictures \-u /path/to/pictures/  
> * **user-list**: Queries and lists user accounts using optional SQL WHERE fragments.  
  * *Example:* moosh user-list \--course 2  
> * **user-login**: Authenticates a user and outputs session cookie string for HTTP impersonation.  
  * *Example:* moosh user-login student1  
> * **user-mod**: Modifies user attributes (password, email, auth method, site superuser status).  
  * *Example:* moosh user-mod \--email new@example.com \--password newpass admin  
> * **user-online**: Displays online users in a simple tabular format.  
  * *Example:* watch moosh user-online \-t 300  
> * **user-unassign-system-role**: Removes a system role assignment from a user.  
  * *Example:* moosh user-unassign-system-role testuser manager  
> * **userprofilefields-export**: Exports custom user profile field definitions to CSV.  
  * *Example:* moosh userprofilefields-export \-p /tmp/fields.csv  
> * **userprofilefields-import**: Imports custom user profile field definitions from CSV.  
  * *Example:* moosh userprofilefields-import user\_profile\_fields.csv

## **3\. Backup, Restore & Course Reset**

> * **backup-info**: Extracts metadata and basic statistics from a Moodle .mbz backup file.  
  * *Example:* moosh backup-info backup.mbz  
> * **course-backup**: Creates a .mbz backup archive for a course.  
  * *Example:* moosh course-backup \-f /tmp/mybackup.mbz 3  
> * **course-reset**: Resets course data based on defined reset options string.  
  * *Example:* moosh course-reset \-s "reset\_forum\_all=1 unenrol\_users=5,6" 17  
> * **course-restore**: Restores a course archive .mbz to a category or existing course (merge/overwrite).  
  * *Example:* moosh course-restore \--overwrite backup.mbz 3  
> * **restore-settings**: Displays all valid restore configuration parameters for the current Moodle site.  
  * *Example:* moosh restore-settings

## **4\. Cache & Performance Log**

> * **apache-parse-extendedlog**: Parses Apache access log files with custom Moodle timing metrics.  
  * *Example:* moosh apache-parse-extendedlog /var/log/apache2/moodle.log  
> * **apache-parse-missing-files**: Searches Apache logs for missing file requests (404s).  
  * *Example:* moosh apache-parse-missing-files apache.log  
> * **apache-parse-perflog**: Converts Apache logs into performance log SQL INSERT statements.  
  * *Example:* moosh apache-parse-perflog apache.log  
> * **cache-add-mem-store**: Configures a new Memcached/Memcache store instance.  
  * *Example:* moosh cache-add-mem-store "TestStore" "localhost"  
> * **cache-add-redis-store**: Configures a new Redis store instance.  
  * *Example:* moosh cache-add-redis-store \--password "123456" "TestStore" "localhost"  
> * **cache-clear**: Purges all Moodle caches (equivalent to "Purge all caches").  
  * *Example:* moosh cache-clear  
> * **cache-config-get**: Retrieves and displays site cache configurations, definitions, and stores.  
  * *Example:* moosh cache-config-get \--all  
> * **cache-course-rebuild**: Rebuilds cache structure for a specific course or all courses.  
  * *Example:* moosh cache-course-rebuild 2  
> * **cache-edit-mappings**: Configures default cache mode store mappings.  
  * *Example:* moosh cache-edit-mappings \--application newstore  
> * **cache-set**: Maps a cache store to a specific cache definition.  
  * *Example:* moosh cache-set core/calendar\_subscriptions redisstore  
> * **cache-store-clear**: Clears a specific cache store or cache definition mapping.  
  * *Example:* moosh cache-store-clear \--definition=core/calendar\_subscriptions redisstore  
> * **context-rebuild**: Rebuilds all site context paths (build\_all\_paths).  
  * *Example:* moosh context-rebuild

## **5\. Categories & Courses**

> * **category-config-set**: Sets column value in mdl\_course\_categories table.  
  * *Example:* moosh category-config-set 1 description "My Description"  
> * **category-create**: Creates a new course category.  
  * *Example:* moosh category-create \-p 6 \-v 1 "My New Category"  
> * **category-delete**: Recursively deletes a category, subcategories, and contained courses.  
  * *Example:* moosh category-delete 2  
> * **category-export**: Exports category structure to XML.  
  * *Example:* moosh category-export 0  
> * **category-import**: Imports category hierarchy from an XML file.  
  * *Example:* moosh category-import category.xml  
> * **category-list**: Lists course categories matching search filters.  
  * *Example:* moosh category-list test  
> * **category-move**: Relocates a category under a new parent category.  
  * *Example:* moosh category-move 5 7  
> * **category-move-courses-from-category-to-another**: Transfers all courses from a source category to a target category.  
  * *Example:* moosh category-move-courses-from-category-to-another 1 2  
> * **category-resortcourses**: Reorders courses and subcategories by fullname, shortname, or idnumber.  
  * *Example:* moosh category-resortcourses \-r 1 shortname  
> * **course-change-format**: Converts a course layout format (e.g., grid to tiles).  
  * *Example:* moosh course-change-format 3 tiles  
> * **course-cleanup**: Tests HTML strings across a course using purify\_html() and outputs cleanable candidates.  
  * *Example:* moosh course-cleanup 3  
> * **course-config-set**: Updates a column in mdl\_course for a single course or an entire category.  
  * *Example:* moosh course-config-set course 42 shortname new\_shortname  
> * **course-create**: Creates one or more courses.  
  * *Example:* moosh course-create \--category 1 \--fullname "Course Name" shortname  
> * **course-delete**: Deletes courses by ID.  
  * *Example:* moosh course-delete 2 3 4  
> * **course-enableselfenrol**: Enables self-enrolment instance on courses with customizable keys and settings.  
  * *Example:* moosh course-enableselfenrol \--key "secretkey" 3  
> * **course-enrol**: Enrols user(s) into a specified course by username or ID.  
  * *Example:* moosh course-enrol \-r teacher \-i 31 21  
> * **course-enrolbyname**: Enrols users by first/last names and course shortname.  
  * *Example:* moosh course-enrolbyname \-r editingteacher \-f John \-l Doe \-c T12345  
> * **course-enrol-change-status**: Enables (0) or disables (1) enrolment instances for a course.  
  * *Example:* moosh course-enrol-change-status \-i=42 \-s=1 2  
> * **course-enrol-list**: Lists all active enrolment instances for given course IDs.  
  * *Example:* moosh course-enrol-list 42  
> * **course-info**: Displays summary information and measures cache rebuild duration for a course.  
  * *Example:* moosh course-info 2  
> * **course-last-visited**: Reports elapsed hours since a course was last accessed.  
  * *Example:* moosh course-last-visited 2  
> * **course-list**: Filters and lists courses matching SQL criteria.  
  * *Example:* moosh course-list "fullname like '%student%'"  
> * **course-move**: Moves courses into a destination category.  
  * *Example:* moosh course-move 5,6,7 2  
> * **course-unenrol**: Removes user enrolment(s) from a course.  
  * *Example:* moosh course-unenrol 2 7 9 12  
> * **section-config-set**: Updates column values in mdl\_course\_sections for course or category sections.  
  * *Example:* moosh section-config-set \-s 2 course 45 name "Describe a picture"

## **6\. Cohorts, Groups & Enrolments**

> * **cohort-create**: Creates system or category cohorts.  
  * *Example:* moosh cohort-create \-c 2 \-i cohort18 "My Cohort"  
> * **cohort-delete**: Deletes cohorts by comma-separated IDs.  
  * *Example:* moosh cohort-delete 42,2012  
> * **cohort-enrol**: Adds a user to a cohort or enrols a cohort into a course.  
  * *Example:* moosh cohort-enrol \-c 4 "My Cohort"  
> * **cohort-enrolfile**: Enrols users into cohorts using a CSV definition file.  
  * *Example:* moosh cohort-enrolfile /path/to/file.csv  
> * **cohort-unenrol**: Removes user IDs from a specified cohort ID.  
  * *Example:* moosh cohort-unenrol 7 20 30 40  
> * **group-assigngrouping**: Assigns course group(s) to a grouping.  
  * *Example:* moosh group-assigngrouping \-G groupingid groupid1 groupid2  
> * **group-create**: Creates a new course group.  
  * *Example:* moosh group-create \--description "Group description" groupname courseid  
> * **group-list**: Lists groups within a course or grouping.  
  * *Example:* moosh group-list courseid  
> * **group-memberadd**: Adds members to a group by user ID or username.  
  * *Example:* moosh group-memberadd \-g 333 111 222  
> * **grouping-create**: Creates a new course grouping.  
  * *Example:* moosh grouping-create \--description "Grouping desc" groupingname courseid

## **7\. Database, SQL & System Operations**

> * **chkdatadir**: Checks read/write permissions of all files/directories in moodledata.  
  * *Example:* sudo \-u www-data moosh chkdatadir  
> * **context-freeze**: Freezes (locks) or un-freezes a context by instance ID and context level.  
  * *Example:* moosh context-freeze 20 50 1  
> * **data-stats**: Displays disk storage usage for dataroot and non-external Moodle files.  
  * *Example:* moosh data-stats \--json  
> * **db-stats**: Reports total database size, top table storage, and key log/grade table metrics.  
  * *Example:* moosh db-stats \-j  
> * **debug-off**: Disables all debugging outputs and turns off theme designer mode.  
  * *Example:* moosh debug-off  
> * **debug-on**: Enables full developer debugging and theme designer mode.  
  * *Example:* moosh debug-on  
> * **file-check**: Checks if database file entries exist physically in moodledata/filedir.  
  * *Example:* moosh file-check \-s 1  
> * **file-datacheck**: Validates file integrity in moodledata by comparing file SHAs against filenames.  
  * *Example:* moosh file-datacheck  
> * **file-dbcheck**: Identifies orphaned physical files in filedir missing from Moodle database.  
  * *Example:* moosh file-dbcheck  
> * **file-delete**: Deletes file records from DB and option to flush trashcan.  
  * *Example:* moosh file-delete \--flush  
> * **file-hash-delete**: Deletes database file records matching a specific SHA1 hash.  
  * *Example:* moosh file-hash-delete 5f8e911d0da441e36f47c5c46f4393269211ca56  
> * **file-list**: Searches and lists database entries in mdl\_files.  
  * *Example:* moosh file-list "contextid=15 AND component='course'"  
> * **file-path**: Displays physical filesystem path for a given file ID or contenthash.  
  * *Example:* moosh file-path da39a3ee5e6b4b0d3255bfef95601890afd80709  
> * **file-upload**: Uploads a local file directly into Moodle file area storage.  
  * *Example:* moosh file-upload \--filepath=drop \--filename=myfile.txt file.txt  
> * **info-context**: Displays metadata for a given context ID from mdl\_context.  
  * *Example:* moosh info-context 123  
> * **maintenance-off**: Disables site maintenance mode.  
  * *Example:* moosh maintenance-off  
> * **maintenance-on**: Enables site maintenance mode with optional custom message.  
  * *Example:* moosh maintenance-on \-m "Upgrading system"  
> * **nagios-check**: Tests admin authentication and returns status in Nagios-compatible string format.  
  * *Example:* moosh nagios-check  
> * **php-eval**: Evaluates arbitrary PHP code within bootstrapped Moodle environment.  
  * *Example:* moosh php-eval 'var\_dump(get\_object\_vars($CFG))'  
> * **report-concurrency**: Calculates online concurrent user metrics for specified date ranges.  
  * *Example:* moosh report-concurrency \-f 20140120 \-t 20140127 \-p 30  
> * **request-select**: Executes custom SQL SELECT queries and returns CSV-formatted results.  
  * *Example:* moosh request-select "select username, email from {user}"  
> * **security-xss-cleanup**: Scans, defuses, or removes potential XSS code from database tables.  
  * *Example:* moosh security-xss-cleanup \--mode=clean  
> * **sql-cli**: Launches interactive DB command-line interface (PostgreSQL, CockroachDB, MySQL).  
  * *Example:* moosh sql-cli  
> * **sql-dump**: Dumps current Moodle database to standard SQL dump stream.  
  * *Example:* moosh sql-dump \> backup.sql  
> * **sql-run**: Executes arbitrary raw SQL queries against Moodle database.  
  * *Example:* moosh sql-run "update {user} set country='PL'"  
> * **task-lock-check**: Displays active DB task locks (MySQL only).  
  * *Example:* moosh task-lock-check \-a  
> * **task-schedule**: Updates run schedules or settings for Moodle scheduled tasks.  
  * *Example:* moosh \-d=\* \-H=1 \-m=1 "\\tool\_messageinbound\\task\\cleanup\_task"  
> * **top**: Displays real-time live log streams from mdl\_logstore\_standard\_log.  
  * *Example:* watch moosh top

## **8\. Developer & Boilerplate Generators**

> * **base-path**: Resolves base plugin path for internal file locations.  
  * *Example:* moosh base-path mod/choice/index.php  
> * **code-check**: Runs Moodle Code Checker on given file/directory paths.  
  * *Example:* moosh code-check \-p path/to/file.php  
> * **dev-langusage**: Parses code files to identify missing or unused language strings.  
  * *Example:* moosh dev-langusage \-c mod\_book mod/book  
> * **dev-versionbump**: Bumps the plugin version integer inside version.php.  
  * *Example:* cd mod/mymodule && moosh dev-versionbump  
> * **download-moodle**: Downloads specified or latest stable Moodle release zip.  
  * *Example:* moosh download-moodle \-v 3.10  
> * **form-add**: Generates form element boilerplate code into form files.  
  * *Example:* moosh form-add advcheckbox checkboxid  
> * **generate-availability**: Generates boilerplate code for a custom availability condition.  
  * *Example:* moosh generate-availability newcondition  
> * **generate-block**: Generates template skeleton for a new block plugin.  
  * *Example:* moosh generate-block myblock  
> * **generate-cfg**: Generates auto-completion stub class file for global $CFG.  
  * *Example:* moosh generate-cfg \> config.class.php  
> * **generate-enrol**: Generates template skeleton for a new enrolment plugin under enrol/.  
  * *Example:* moosh generate-enrol myenrol  
> * **generate-filemanager**: Outputs reference boilerplate code for filepicker API usage.  
  * *Example:* moosh generate-filemanager  
> * **generate-files**: Populates course with resource dummy files of specified count and size.  
  * *Example:* moosh generate-files 4 1000 1024  
> * **generate-form**: Generates class structure for Moodle form definition file.  
  * *Example:* moosh generate-form edit  
> * **generate-gradeexport**: Generates template skeleton for custom grade export plugin.  
  * *Example:* moosh generate-gradeexport myexport  
> * **generate-gradereport**: Generates template skeleton for custom grade report plugin.  
  * *Example:* moosh generate-gradereport myreport  
> * **generate-lang**: Scans files and appends missing language string keys to language files.  
  * *Example:* moosh generate-lang edit\_form.php  
> * **generate-local**: Generates template skeleton for a local plugin under local/.  
  * *Example:* moosh generate-local myplugin  
> * **generate-messageoutput**: Generates template skeleton for custom message output processor.  
  * *Example:* moosh generate-messageoutput myprocessor  
> * **generate-module**: Generates template skeleton for a new activity module plugin under mod/.  
  * *Example:* moosh generate-module mymodule  
> * **generate-moosh**: Generates command skeleton to extend moosh CLI functionality.  
  * *Example:* moosh generate-moosh my-command  
> * **generate-qtype**: Generates template skeleton for a new question type plugin.  
  * *Example:* moosh generate-qtype myqtype  
> * **generate-userprofilefield**: Generates template skeleton for a custom user profile field.  
  * *Example:* moosh generate-userprofilefield newfield  
> * **generate-ws**: Generates template skeleton for a webservice plugin.  
  * *Example:* moosh generate-ws myws  
> * **lang-compare**: Compares string keys between two language files to find differences.  
  * *Example:* moosh lang-compare file1.php file2.php  
> * **language-install**: Installs language pack by language code.  
  * *Example:* moosh language-install fr  
> * **languages-update**: Updates all existing installed site language packs.  
  * *Example:* moosh languages-update

## **9\. Grades, Badges & Quizzes**

> * **badge-delete**: Deletes badges matching SQL selection strings.  
  * *Example:* moosh badge-delete "courseid=433 AND status=0"  
> * **badge-delete-duplicates**: Cleans duplicate badges sharing timecreated and courseid.  
  * *Example:* moosh badge-delete-duplicates  
> * **gradebook-export**: Exports course gradebook items to TXT, CSV, ODS, or XML format.  
  * *Example:* moosh gradebook-export \-s comma \-f txt 4755,4756 40 \> grades.csv  
> * **gradebook-import**: Imports course grades from a CSV file.  
  * *Example:* moosh gradebook-import gradebook.csv course\_id  
> * **gradecategory-create**: Creates a grade category in a course.  
  * *Example:* moosh gradecategory-create \-n CategoryName \-a aggregation parent\_id course\_id  
> * **gradecategory-list**: Lists course grade categories with filter criteria.  
  * *Example:* moosh gradecategory-list courseid=26  
> * **gradeitem-create**: Creates custom grade items within a course and category.  
  * *Example:* moosh gradeitem-create \--itemname=Bonus 37 527  
> * **gradeitem-list**: Lists course grade items with filter criteria.  
  * *Example:* moosh gradeitem-list courseid=26  
> * **question-export**: Exports course/category question bank items to JSON format.  
  * *Example:* moosh question-export \-C 3 \-f my-questions \-r  
> * **question-import**: Imports question items from an XML file into a target quiz instance.  
  * *Example:* moosh question-import path/to/question.xml 2  
> * **questionbank-import**: Imports XML/GIFT question files directly into a Question Bank category.  
  * *Example:* moosh questionbank-import path/to/question.xml 10  
> * **questioncategory-create**: Creates a new question category in context.  
  * *Example:* moosh questioncategory-create \-p 6044 \-c 754 "New Category"  
> * **quiz-delete-attempts**: Deletes all student attempt submissions for a specified quiz ID.  
  * *Example:* moosh quiz-delete-attempts 2

## **10\. Plugins, Settings, Themes & Web Services**

> * **block-add**: Adds a block instance to a target context/region.  
  * *Example:* moosh block-add course 32 calendar\_month course-view-\* side-post 0  
> * **block-manage**: Shows or hides blocks site-wide.  
  * *Example:* moosh block-manage hide calendar  
> * **config-export**: Exports site configuration settings (mdl\_config) to JSON file.  
  * *Example:* moosh config-export \--output-file=config.json  
> * **config-get**: Reads global configuration parameters or plugin config parameters.  
  * *Example:* moosh config-get core dirroot  
> * **config-import**: Imports settings from JSON into mdl\_config and purges cache.  
  * *Example:* moosh config-import \--input-file=config.json  
> * **config-plugin-export**: Exports complete configuration settings of a plugin to XML.  
  * *Example:* moosh config-plugin-export book  
> * **config-plugin-import**: Imports plugin settings from an XML file.  
  * *Example:* moosh config-plugin-import plugin\_config.xml  
> * **config-plugins**: Lists plugins that store settings in config\_plugins table.  
  * *Example:* moosh config-plugins theme\_  
> * **config-set**: Sets site core or plugin configuration values.  
  * *Example:* moosh config-set debug 32767  
> * **delete-missingplugins**: Uninstalls orphaned plugins whose files no longer exist on disk.  
  * *Example:* moosh delete-missingplugins  
> * **event-fire**: Dispatches a site event using JSON payload.  
  * *Example:* moosh event-fire report\_log\\\\event\\\\report\_viewed '{"contextid":1}'  
> * **event-list**: Lists all available triggering events in Moodle core/plugins.  
  * *Example:* moosh event-list  
> * **filter-set**: Sets global filter execution state (1=On, \-1=Off/Available, \-9999=Off).  
  * *Example:* moosh filter-set mediaplugin \-9999  
> * **h5p-core-contenttypes-export**: Exports H5P core content types to CSV.  
  * *Example:* moosh h5p-core-contenttypes-export \-n types.csv  
> * **h5p-core-libraries-export**: Exports H5P core libraries to CSV.  
  * *Example:* moosh h5p-core-libraries-export \-n libs.csv  
> * **h5p-plugin-contenttypes-export**: Exports H5P plugin content types to CSV.  
  * *Example:* moosh h5p-plugin-contenttypes-export \-n types.csv  
> * **h5p-plugin-libraries-export**: Exports H5P plugin libraries to CSV.  
  * *Example:* moosh h5p-plugin-libraries-export \-n libs.csv  
> * **info**: Displays plugin details for current working directory.  
  * *Example:* moosh info  
> * **info-plugins**: Lists supported plugin types and their install directories.  
  * *Example:* moosh info-plugins  
> * **plugin-download**: Downloads plugin package zip matching specified Moodle version.  
  * *Example:* moosh plugin-download \-v 3.9 block\_fastnav  
> * **plugin-hideshow**: Enable (1) or disable (0) plugin instances across system contexts.  
  * *Example:* moosh plugin-hideshow mod chat 0  
> * **plugin-install**: Downloads and installs plugins directly from Moodle.org directory.  
  * *Example:* moosh plugin-install block\_checklist  
> * **plugin-list**: Queries available plugins from Moodle.org repository.  
  * *Example:* moosh plugin-list  
> * **plugin-uninstall**: Uninstalls a plugin and cleans files and database tables.  
  * *Example:* moosh plugin-uninstall theme\_elegance  
> * **plugins-usage**: Analyzes and reports plugin utilization stats across the site.  
  * *Example:* moosh plugins-usage \-c 1  
> * **theme-info**: Displays active themes used on the site.  
  * *Example:* moosh theme-info  
> * **theme-settings-export**: Archives theme settings and uploads into a .tar.gz file.  
  * *Example:* moosh theme-settings-export \--themename boost  
> * **theme-settings-import**: Restores theme settings and assets from a .tar.gz archive.  
  * *Example:* moosh theme-settings-import boost\_settings.tar.gz  
> * **webservice-call**: Executes a Moodle Web Service function call with parameters.  
  * *Example:* moosh webservice-call \--token \<TOKEN\> \--params userid=3 core\_enrol\_get\_users\_courses  
> * **webservice-install**: Creates Web Service configuration, roles, system user, and issues authentication token.  
  * *Example:* moosh webservice-install wsservicename 'mod/forum:viewdiscussion'
