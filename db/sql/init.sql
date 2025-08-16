BEGIN;

CREATE SCHEMA IF NOT EXISTS tocaqui;
SET SEARCH_PATH TO tocaqui;
SET tocaqui.soft_delete_disabled TO 'off';

--------------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION before_delete_set_valid_to_instead()
	RETURNS TRIGGER
	LANGUAGE PLPGSQL AS
$trigger_function$
DECLARE
	_soft_delete_enabled TEXT := CURRENT_SETTING('tocaqui.soft_delete_disabled', TRUE);
BEGIN
	IF _soft_delete_enabled IS NOT NULL AND LOWER(_soft_delete_enabled) = 'off' THEN
		RETURN OLD;
	END IF;

	EXECUTE FORMAT(
		$$UPDATE %s.%s SET valid_to = NOW() WHERE id = $1$$,
		TG_TABLE_SCHEMA,
		TG_TABLE_NAME
	) USING OLD.id;

	RETURN NULL;
END;
$trigger_function$;

--------------------------------------------------------------------------------

CREATE TYPE file AS (
	filename VARCHAR,
	filepath VARCHAR
);

CREATE TABLE person (
	id              BIGINT       NOT NULL GENERATED ALWAYS AS IDENTITY,
	name            VARCHAR(255) NOT NULL,
	email           VARCHAR(255) NOT NULL,
	mobile_number   VARCHAR(13),
	cpf             VARCHAR(11),
	profile_picture file,
	previous_id     BIGINT,
	author_id       BIGINT,
	valid_from      TIMESTAMPTZ           DEFAULT NOW(),
	valid_to        TIMESTAMPTZ,
	CONSTRAINT person_pk          PRIMARY KEY (id),
	CONSTRAINT person_fk_previous FOREIGN KEY (previous_id) REFERENCES person (id),
	CONSTRAINT person_fk_author   FOREIGN KEY (author_id)   REFERENCES person (id),
	CONSTRAINT person_ck_previous CHECK (previous_id <> id),
	CONSTRAINT person_ck_valid    CHECK (valid_to IS NULL OR valid_from < valid_to)
);

CREATE UNIQUE INDEX person_uq_previous_id
	ON person (previous_id)
	WHERE valid_to IS NULL;
CREATE UNIQUE INDEX person_uq_email
	ON person (email)
	WHERE valid_to IS NULL;
CREATE UNIQUE INDEX person_uq_mobile_number
	ON person (mobile_number)
	WHERE valid_to IS NULL;
CREATE UNIQUE INDEX person_uq_cpf
	ON person (cpf)
	WHERE valid_to IS NULL;

CREATE TRIGGER person_tg_before_delete_set_valid_to_instead
	BEFORE DELETE ON person
	FOR EACH ROW
	EXECUTE FUNCTION before_delete_set_valid_to_instead();

CREATE OR REPLACE FUNCTION before_update_preserve_person_history()
	RETURNS TRIGGER
	LANGUAGE PLPGSQL AS
$trigger_function$
DECLARE
	_previous_id BIGINT;
BEGIN
	IF LOWER(CURRENT_SETTING('tocaqui.save_update', TRUE)) = 'off' THEN
		RETURN NEW;
	END IF;

	INSERT INTO person (
		display_name, email, mobile_number, cpf, profile_picture,
		previous_id, author_id, valid_from, valid_to
	) VALUES (
		OLD.display_name, OLD.email, OLD.mobile_number, OLD.cpf, OLD.profile_picture,
		OLD.previous_id, OLD.author_id, OLD.valid_from, NOW()
	) RETURNING id INTO _previous_id;

	NEW.previous_id := _previous_id;
	NEW.valid_from  := NOW();

	RETURN NEW;
END;
$trigger_function$;

CREATE TRIGGER person_tg_before_update_preserve_history
	BEFORE UPDATE ON person
	FOR EACH ROW
	EXECUTE FUNCTION before_update_preserve_person_history();

--------------------------------------------------------------------------------

CREATE TYPE user_token AS (
	token   VARCHAR,
	expires TIMESTAMPTZ
);

CREATE TABLE credential (
	id               BIGINT      NOT NULL GENERATED ALWAYS AS IDENTITY,
	person_id        BIGINT      NOT NULL,
	password         VARCHAR(60) NOT NULL,
	activation_token user_token,
	recovery_token   user_token,
	previous_id      BIGINT,
	author_id        BIGINT,
	valid_from       TIMESTAMPTZ NOT NULL,
	valid_to         TIMESTAMPTZ,
	CONSTRAINT credential_pk          PRIMARY KEY (id),
	CONSTRAINT credential_fk_person   FOREIGN KEY (person_id)   REFERENCES person     (id),
	CONSTRAINT credential_fk_author   FOREIGN KEY (author_id)   REFERENCES person     (id),
	CONSTRAINT credential_fk_previous FOREIGN KEY (previous_id) REFERENCES credential (id),
	CONSTRAINT credential_ck_previous CHECK (previous_id <> id),
	CONSTRAINT credential_ck_valid    CHECK (valid_to IS NULL OR valid_from < valid_to)
);

CREATE UNIQUE INDEX credential_previous_id
	ON credential (previous_id)
	WHERE valid_to IS NULL;
CREATE UNIQUE INDEX credential_uq_person
	ON credential (person_id)
	WHERE valid_to IS NULL;
CREATE UNIQUE INDEX credential_uq_previous_id
	ON credential (previous_id)
	WHERE valid_to IS NULL;

CREATE TRIGGER credential_tg_before_delete_set_valid_to_instead
	BEFORE DELETE ON credential
	FOR EACH ROW
	EXECUTE FUNCTION before_delete_set_valid_to_instead();

CREATE OR REPLACE FUNCTION before_update_preserve_credential_history()
	RETURNS TRIGGER
	LANGUAGE PLPGSQL AS
$trigger_function$
DECLARE
	_previous_id BIGINT;
BEGIN
	IF LOWER(CURRENT_SETTING('tocaqui.save_update', TRUE)) = 'off' THEN
		RETURN NEW;
	END IF;

	INSERT INTO credential (
		person_id, password, activation_code, recovery_code,
		previous_id, author_id, valid_from, valid_to
	) VALUES (
		OLD.person_id, OLD.password, OLD.activation_code, OLD.recovery_code,
		OLD.previous_id, OLD.author_id, OLD.valid_from, NOW()
	) RETURNING id INTO _previous_id;

	NEW.previous_id := _previous_id;
	NEW.valid_from  := NOW();

	RETURN NEW;
END;
$trigger_function$;

CREATE TRIGGER credential_tg_before_update_preserve_history
	BEFORE UPDATE ON credential
	FOR EACH ROW
	EXECUTE FUNCTION before_update_preserve_credential_history();

--------------------------------------------------------------------------------

CREATE TYPE permission AS ENUM (
	'admin',
	'teacher'
);

CREATE TABLE authority (
	id         BIGINT      NOT NULL GENERATED ALWAYS AS IDENTITY,
	permission permission  NOT NULL,
	person_id  BIGINT      NOT NULL,
	author_id  BIGINT,
	valid_from TIMESTAMPTZ NOT NULL DEFAULT NOW(),
	valid_to   TIMESTAMPTZ,
	CONSTRAINT authority_pk          PRIMARY KEY (id),
	CONSTRAINT authority_fk_person   FOREIGN KEY (person_id) REFERENCES person (id),
	CONSTRAINT authority_fk_author   FOREIGN KEY (author_id) REFERENCES person (id),
	CONSTRAINT authority_ck_valid    CHECK (valid_to IS NULL OR valid_from < valid_to)
);

CREATE UNIQUE INDEX authority_uq
	ON authority (permission, person_id)
	WHERE valid_to IS NULL;

CREATE TRIGGER authority_tg_before_delete_set_valid_to_instead
	BEFORE DELETE ON authority
	FOR EACH ROW
	EXECUTE FUNCTION before_delete_set_valid_to_instead();

--------------------------------------------------------------------------------

CREATE TABLE user_session (
	id            BIGINT      NOT NULL GENERATED ALWAYS AS IDENTITY,
	person_id     BIGINT      NOT NULL,
	ip_address    INET,
	access_token  user_token,
	refresh_token user_token,
	login_date    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
	logout_date   TIMESTAMPTZ,
	CONSTRAINT user_session_pk           PRIMARY KEY (id),
	CONSTRAINT user_session_fk_person_id FOREIGN KEY (person_id) REFERENCES person (id),
	CONSTRAINT user_session_ck_dates     CHECK (logout_date IS NULL OR login_date < logout_date)
);

--------------------------------------------------------------------------------

CREATE TABLE course (
	id                BIGINT       NOT NULL GENERATED ALWAYS AS IDENTITY,
	teacher_id        BIGINT       NOT NULL,
	name              VARCHAR(255) NOT NULL,
	description       TEXT,
	lesson_price      NUMERIC(8,2) NOT NULL DEFAULT 0,
	thumbnail_picture file,
	galery_pictures   file[],
	previous_id       BIGINT,
	author_id         BIGINT,
	valid_from        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
	valid_to          TIMESTAMPTZ,
	CONSTRAINT course_pk          PRIMARY KEY (id),
	CONSTRAINT course_fk_teacher  FOREIGN KEY (teacher_id)  REFERENCES person (id),
	CONSTRAINT course_fk_author   FOREIGN KEY (author_id)   REFERENCES person (id),
	CONSTRAINT course_fk_previous FOREIGN KEY (previous_id) REFERENCES course (id),
	CONSTRAINT course_ck_previous CHECK (previous_id <> id),
	CONSTRAINT course_ck_valid    CHECK (valid_to IS NULL OR valid_from < valid_to)
);

CREATE UNIQUE INDEX course_previous_id
	ON course (previous_id)
	WHERE valid_to IS NULL;
CREATE UNIQUE INDEX course_uq_name
	ON course (name, teacher_id)
	WHERE valid_to IS NULL;

CREATE TRIGGER course_tg_before_delete_set_valid_to_instead
	BEFORE DELETE ON course
	FOR EACH ROW
	EXECUTE FUNCTION before_delete_set_valid_to_instead();

CREATE OR REPLACE FUNCTION before_update_preserve_course_history()
	RETURNS TRIGGER
	LANGUAGE PLPGSQL AS
$trigger_function$
DECLARE
	_previous_id BIGINT;
BEGIN
	IF LOWER(CURRENT_SETTING('tocaqui.save_update', TRUE)) = 'off' THEN
		RETURN NEW;
	END IF;

	INSERT INTO course (
		teacher_id, name, description, lesson_price,
		thumbnail_picture, galery_pictures,
		previous_id, author_id, valid_from, valid_to
	) VALUES (
		OLD.teacher_id, OLD.name, OLD.description, OLD.lesson_price,
		OLD.thumbnail_picture, OLD.galery_pictures,
		OLD.previous_id, OLD.author_id, OLD.valid_from, NOW()
	) RETURNING id INTO _previous_id;

	NEW.previous_id := _previous_id;
	NEW.valid_from  := NOW();

	RETURN NEW;
END;
$trigger_function$;

CREATE TRIGGER course_tg_before_update_preserve_history
	BEFORE UPDATE ON course
	FOR EACH ROW
	EXECUTE FUNCTION before_update_preserve_course_history();

--------------------------------------------------------------------------------

CREATE TABLE category (
	id           BIGINT       NOT NULL GENERATED ALWAYS AS IDENTITY,
	name         VARCHAR(255) NOT NULL,
	description  TEXT,
	logo_picture file,
	previous_id  BIGINT,
	author_id    BIGINT,
	valid_from   TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
	valid_to     TIMESTAMPTZ,
	CONSTRAINT category_pk          PRIMARY KEY (id),
	CONSTRAINT category_fk_author   FOREIGN KEY (author_id)   REFERENCES person   (id),
	CONSTRAINT category_fk_previous FOREIGN KEY (previous_id) REFERENCES category (id),
	CONSTRAINT category_ck_previous CHECK (previous_id <> id),
	CONSTRAINT category_ck_valid    CHECK (valid_to IS NULL OR valid_from < valid_to)
);

CREATE UNIQUE INDEX category_uq_name
	ON category (name)
	WHERE valid_to IS NULL;

CREATE TRIGGER category_tg_before_delete_set_valid_to_instead
	BEFORE DELETE ON category
	FOR EACH ROW
	EXECUTE FUNCTION before_delete_set_valid_to_instead();

CREATE OR REPLACE FUNCTION before_update_preserve_category_history()
	RETURNS TRIGGER
	LANGUAGE PLPGSQL AS
$trigger_function$
DECLARE
	_previous_id BIGINT;
BEGIN
	IF LOWER(CURRENT_SETTING('tocaqui.save_update', TRUE)) = 'off' THEN
		RETURN NEW;
	END IF;

	INSERT INTO category (
		name, description, logo_picture,
		previous_id, author_id, valid_from, valid_to
	) VALUES (
		OLD.name, OLD.description, OLD.logo_picture,
		OLD.previous_id, OLD.author_id, OLD.valid_from, NOW()
	) RETURNING id INTO _previous_id;

	NEW.previous_id := _previous_id;
	NEW.valid_from  := NOW();

	RETURN NEW;
END;
$trigger_function$;

CREATE TRIGGER category_tg_before_update_preserve_history
	BEFORE UPDATE ON category
	FOR EACH ROW
	EXECUTE FUNCTION before_update_preserve_category_history();

--------------------------------------------------------------------------------

CREATE TABLE course_category (
	id          BIGINT      NOT NULL GENERATED ALWAYS AS IDENTITY,
	course_id   BIGINT      NOT NULL,
	category_id BIGINT      NOT NULL,
	author_id   BIGINT,
	valid_from  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
	valid_to    TIMESTAMPTZ,
	CONSTRAINT course_category_pk          PRIMARY KEY (id),
	CONSTRAINT course_category_fk_course   FOREIGN KEY (course_id)   REFERENCES course   (id),
	CONSTRAINT course_category_fk_category FOREIGN KEY (category_id) REFERENCES category (id),
	CONSTRAINT course_category_fk_author   FOREIGN KEY (author_id)   REFERENCES person   (id),
	CONSTRAINT course_category_ck_valid    CHECK (valid_to IS NULL OR valid_from < valid_to)
);

CREATE UNIQUE INDEX course_category_uq
	ON course_category (course_id, category_id)
	WHERE valid_to IS NULL;

CREATE TRIGGER course_category_tg_before_delete_set_valid_to_instead
	BEFORE DELETE ON course_category
	FOR EACH ROW
	EXECUTE FUNCTION before_delete_set_valid_to_instead();

--------------------------------------------------------------------------------

CREATE TABLE lesson (
	id          BIGINT       NOT NULL GENERATED ALWAYS AS IDENTITY,
	course_id   BIGINT       NOT NULL,
	student_id  BIGINT       NOT NULL,
	price       NUMERIC(8,2) NOT NULL DEFAULT 0,
	scheduled   TSTZRANGE    NOT NULL,
	previous_id BIGINT,
	author_id   BIGINT,
	valid_from  TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
	valid_to    TIMESTAMPTZ,
	CONSTRAINT lesson_pk          PRIMARY KEY (id),
	CONSTRAINT lesson_fk_course   FOREIGN KEY (course_id)   REFERENCES course (id),
	CONSTRAINT lesson_fk_student  FOREIGN KEY (student_id)  REFERENCES person (id),
	CONSTRAINT lesson_fk_author   FOREIGN KEY (author_id)   REFERENCES person (id),
	CONSTRAINT lesson_fk_previous FOREIGN KEY (previous_id) REFERENCES lesson (id),
	CONSTRAINT lesson_ck_previous CHECK (previous_id <> id),
	CONSTRAINT lesson_ck_valid    CHECK (valid_to IS NULL OR valid_from < valid_to),
	CONSTRAINT lesson_ck_scheduled_time CHECK (
		LOWER(scheduled) IS NOT NULL
		AND UPPER(scheduled) IS NOT NULL
		AND LOWER(scheduled) < UPPER(scheduled)
	)
);

CREATE TRIGGER lesson_tg_before_delete_set_valid_to_instead
	BEFORE DELETE ON lesson
	FOR EACH ROW
	EXECUTE FUNCTION before_delete_set_valid_to_instead();

CREATE OR REPLACE FUNCTION before_update_preserve_lesson_history()
	RETURNS TRIGGER
	LANGUAGE PLPGSQL AS
$trigger_function$
DECLARE
	_previous_id BIGINT;
BEGIN
	IF LOWER(CURRENT_SETTING('tocaqui.save_update', TRUE)) = 'off' THEN
		RETURN NEW;
	END IF;

	INSERT INTO lesson (
		course_id, student_id, price, scheduled,
		previous_id, author_id, valid_from, valid_to
	) VALUES (
		OLD.course_id, OLD.student_id, OLD.price, OLD.scheduled,
		OLD.previous_id, OLD.author_id, OLD.valid_from, NOW()
	) RETURNING id INTO _previous_id;

	NEW.previous_id := _previous_id;
	NEW.valid_from  := NOW();

	RETURN NEW;
END;
$trigger_function$;

COMMIT;
