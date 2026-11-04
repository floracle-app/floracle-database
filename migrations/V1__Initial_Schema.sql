-- ============================================================================
-- Floracle Database Architecture & Initial Schema
-- Note: Enable pg_partman and pg_cron extensions in Supabase before running.
-- ============================================================================

-- ============================================================================
-- 0. CLEAN TEARDOWN (Ensures script is 100% idempotent and can be re-run safely)
-- ============================================================================
DO $$ 
BEGIN
    IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'partman' AND tablename = 'part_config') THEN
        DELETE FROM partman.part_config WHERE parent_table LIKE 'public.%';
    END IF;
    IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'extensions' AND tablename = 'part_config') THEN
        DELETE FROM extensions.part_config WHERE parent_table LIKE 'public.%';
    END IF;
EXCEPTION WHEN OTHERS THEN
    -- Ignore if partman is not installed
END $$;

-- Unschedule existing cron jobs to prevent duplicate schedule errors on re-run
DO $$
DECLARE
    r RECORD;
BEGIN
    IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'cron' AND tablename = 'job') THEN
        FOR r IN (
            SELECT jobid FROM cron.job 
            WHERE jobname IN (
                'pg_partman_maintenance',
                'cleanup_care_log',
                'cleanup_zone_reading_retention',
                'cleanup_vessel_reading_retention',
                'cleanup_climate_reading_6mo',
                'cleanup_care_logs',
                'cleanup_zone_readings_retention',
                'cleanup_vessel_readings_retention',
                'cleanup_climate_readings_6mo'
            )
        ) LOOP
            PERFORM cron.unschedule(r.jobid);
        END LOOP;
    END IF;
EXCEPTION WHEN OTHERS THEN
    -- Ignore if cron is not installed
END $$;

-- Drop all partitioned tables and partition children
DROP TABLE IF EXISTS public.zone_reading CASCADE;
DROP TABLE IF EXISTS public.vessel_reading CASCADE;
DROP TABLE IF EXISTS public.climate_reading CASCADE;
DROP TABLE IF EXISTS public.zone_readings CASCADE;
DROP TABLE IF EXISTS public.vessel_readings CASCADE;
DROP TABLE IF EXISTS public.climate_readings CASCADE;

-- Drop all singular tables
DROP TABLE IF EXISTS public.zip_code CASCADE;
DROP TABLE IF EXISTS public.vessel_alert CASCADE;
DROP TABLE IF EXISTS public.suggestion CASCADE;
DROP TABLE IF EXISTS public.alert CASCADE;
DROP TABLE IF EXISTS public.alert_type CASCADE;
DROP TABLE IF EXISTS public.care_log CASCADE;
DROP TABLE IF EXISTS public.care_action_type CASCADE;
DROP TABLE IF EXISTS public.watering_prediction CASCADE;
DROP TABLE IF EXISTS public.prediction_type CASCADE;
DROP TABLE IF EXISTS public.plant CASCADE;
DROP TABLE IF EXISTS public.vessel_data CASCADE;
DROP TABLE IF EXISTS public.zone_data CASCADE;
DROP TABLE IF EXISTS public.vessel_sensor CASCADE;
DROP TABLE IF EXISTS public.zone_sensor CASCADE;
DROP TABLE IF EXISTS public.vessel CASCADE;
DROP TABLE IF EXISTS public.zone CASCADE;
DROP TABLE IF EXISTS public."user" CASCADE;
DROP TABLE IF EXISTS public.climate CASCADE;

-- Drop any lingering plural tables
DROP TABLE IF EXISTS public.zip_codes CASCADE;
DROP TABLE IF EXISTS public.alerts CASCADE;
DROP TABLE IF EXISTS public.alert_types CASCADE;
DROP TABLE IF EXISTS public.care_logs CASCADE;
DROP TABLE IF EXISTS public.care_action_types CASCADE;
DROP TABLE IF EXISTS public.watering_predictions CASCADE;
DROP TABLE IF EXISTS public.prediction_types CASCADE;
DROP TABLE IF EXISTS public.plants CASCADE;
DROP TABLE IF EXISTS public.vessel_sensors CASCADE;
DROP TABLE IF EXISTS public.zone_sensors CASCADE;
DROP TABLE IF EXISTS public.vessels CASCADE;
DROP TABLE IF EXISTS public.zones CASCADE;
DROP TABLE IF EXISTS public.users CASCADE;
DROP TABLE IF EXISTS public.climates CASCADE;

-- ============================================================================
-- 1. BASE APPLICATION TABLES (Singular Naming matching Spring Boot @Table)
-- ============================================================================

-- Zip Code Reference Lookup (For Open-Meteo Geocoding)
CREATE TABLE zip_code (
    zip_code VARCHAR(10) PRIMARY KEY,
    latitude DECIMAL NOT NULL,
    longitude DECIMAL NOT NULL
);
CREATE INDEX idx_zip_code_coords ON zip_code (latitude, longitude);

-- Climate Baselines
CREATE TABLE climate (
    region_id VARCHAR(30) PRIMARY KEY,
    latitude DECIMAL NOT NULL,
    longitude DECIMAL NOT NULL,
    winter_solar_avg DECIMAL,
    summer_solar_avg DECIMAL,
    min_temp_c DECIMAL,
    max_temp_c DECIMAL,
    last_updated TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Users (Double-quoted because 'user' is a reserved keyword in PostgreSQL)
CREATE TABLE "user" (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    climate_id VARCHAR(30),
    first_name VARCHAR(255),
    last_name VARCHAR(255),
    email VARCHAR(255) UNIQUE NOT NULL,
    username VARCHAR(255) UNIQUE,
    password VARCHAR(255) NOT NULL,
    zipcode VARCHAR(10),
    theme VARCHAR(50) DEFAULT 'Dark',
    notifications_enabled BOOLEAN DEFAULT TRUE,
    data_retention_days INT DEFAULT 180,
    temp_unit VARCHAR(10) DEFAULT 'F',
    light_unit VARCHAR(10) DEFAULT 'lux',
    pot_size_unit VARCHAR(10) DEFAULT 'in',
    session_id UUID,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_user_climate FOREIGN KEY (climate_id) REFERENCES climate(region_id) ON DELETE SET NULL
);

-- Zones
CREATE TABLE zone (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    name VARCHAR(255) NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_zone_user FOREIGN KEY (user_id) REFERENCES "user"(id) ON DELETE CASCADE
);

-- Zone Sensors
CREATE TABLE zone_sensor (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    zone_id UUID NOT NULL,
    model VARCHAR(255),
    paired_at TIMESTAMP,
    CONSTRAINT fk_zone_sensor_zone FOREIGN KEY (zone_id) REFERENCES zone(id) ON DELETE CASCADE
);

-- Vessels (Pots)
CREATE TABLE vessel (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    zone_id UUID NOT NULL,
    plant_id UUID,
    vessel_label VARCHAR(255),
    soil_type VARCHAR(255),
    vessel_size INT,
    photo_url VARCHAR(500),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_vessel_zone FOREIGN KEY (zone_id) REFERENCES zone(id) ON DELETE CASCADE
);

-- Plants
CREATE TABLE plant (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vessel_id UUID,
    nickname VARCHAR(255),
    common_name VARCHAR(255),
    species VARCHAR(255),
    care_level VARCHAR(255),
    maintenance VARCHAR(255),
    watering_benchmark_days INT,
    poisonous_to_humans BOOLEAN,
    poisonous_to_pets BOOLEAN,
    description TEXT,
    light_min INT,
    light_max INT,
    moisture_min INT,
    moisture_max INT,
    humidity_min INT,
    humidity_max INT,
    temp_min INT,
    temp_max INT,
    default_photo_url VARCHAR(500),
    added_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_plant_vessel FOREIGN KEY (vessel_id) REFERENCES vessel(id) ON DELETE SET NULL
);

-- Optional circular link constraint for vessel.plant_id
ALTER TABLE vessel ADD CONSTRAINT fk_vessel_plant FOREIGN KEY (plant_id) REFERENCES plant(id) ON DELETE SET NULL;

-- Vessel Sensors
CREATE TABLE vessel_sensor (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
    model VARCHAR(255),
    dry_val INT,
    wet_val INT,
    paired_at TIMESTAMP,
    last_calibrated TIMESTAMP,
    CONSTRAINT fk_vessel_sensor_vessel FOREIGN KEY (vessel_id) REFERENCES vessel(id) ON DELETE CASCADE
);

-- Care Action Types
CREATE TABLE care_action_type (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255),
    description VARCHAR(500)
);

-- Care Logs
CREATE TABLE care_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plant_id UUID NOT NULL,
    action_type_id UUID NOT NULL,
    note VARCHAR(500),
    logged_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_care_log_plant FOREIGN KEY (plant_id) REFERENCES plant(id) ON DELETE CASCADE,
    CONSTRAINT fk_care_log_action FOREIGN KEY (action_type_id) REFERENCES care_action_type(id) ON DELETE RESTRICT
);

-- Alert Types
CREATE TABLE alert_type (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255),
    severity VARCHAR(100),
    description VARCHAR(500)
);

-- Alerts (legacy reference table)
CREATE TABLE alert (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plant_id UUID NOT NULL,
    alert_type_id UUID NOT NULL,
    message VARCHAR(500),
    due_at TIMESTAMP,
    resolved BOOLEAN DEFAULT FALSE,
    CONSTRAINT fk_alert_plant FOREIGN KEY (plant_id) REFERENCES plant(id) ON DELETE CASCADE,
    CONSTRAINT fk_alert_type FOREIGN KEY (alert_type_id) REFERENCES alert_type(id) ON DELETE RESTRICT
);

-- Suggestions (care advice linked to an alert type — populated by AlertService)
CREATE TABLE suggestion (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    alert_type VARCHAR(30) NOT NULL,
    title VARCHAR(100) NOT NULL,
    body TEXT NOT NULL,
    priority INT NOT NULL DEFAULT 1,
    active BOOLEAN NOT NULL DEFAULT TRUE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT suggestion_alert_type_title_key UNIQUE (alert_type, title)
);
CREATE INDEX idx_suggestion_type ON suggestion (alert_type, priority);

-- Vessel Alerts (the live alert log written by AlertService / AlertCheckJob)
CREATE TABLE vessel_alert (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
    suggestion_id UUID,
    type VARCHAR(30) NOT NULL,
    severity VARCHAR(10) NOT NULL,
    message VARCHAR(255) NOT NULL,
    triggered_value DOUBLE PRECISION,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    resolved_at TIMESTAMPTZ,
    CONSTRAINT fk_vessel_alert_vessel FOREIGN KEY (vessel_id) REFERENCES vessel(id) ON DELETE CASCADE,
    CONSTRAINT fk_vessel_alert_suggestion FOREIGN KEY (suggestion_id) REFERENCES suggestion(id) ON DELETE SET NULL
);
CREATE INDEX idx_vessel_alert_vessel_open ON vessel_alert (vessel_id, type) WHERE (resolved_at IS NULL);
CREATE INDEX idx_vessel_alert_created ON vessel_alert (created_at DESC);

-- Vessel Data (telemetry records per vessel with composite key, matching Spring Boot VesselData)
CREATE TABLE vessel_data (
    vessel_id UUID NOT NULL,
    val_timestamp TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    soil_temperature DOUBLE PRECISION,
    raw_moisture INTEGER,
    moisture_percent INTEGER,
    PRIMARY KEY (vessel_id, val_timestamp),
    CONSTRAINT fk_vessel_data_vessel FOREIGN KEY (vessel_id) REFERENCES vessel(id) ON DELETE CASCADE
);
CREATE INDEX idx_vessel_data_ts ON vessel_data (vessel_id, val_timestamp DESC);

-- Zone Data (telemetry records per zone with composite key, matching Spring Boot ZoneData)
CREATE TABLE zone_data (
    zone_id UUID NOT NULL,
    val_timestamp TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ambient_temperature DOUBLE PRECISION,
    ambient_humidity DOUBLE PRECISION,
    lux DOUBLE PRECISION,
    PRIMARY KEY (zone_id, val_timestamp),
    CONSTRAINT fk_zone_data_zone FOREIGN KEY (zone_id) REFERENCES zone(id) ON DELETE CASCADE
);
CREATE INDEX idx_zone_data_ts ON zone_data (zone_id, val_timestamp DESC);

-- Prediction Types
CREATE TABLE prediction_type (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255)
);

-- Watering Predictions
CREATE TABLE watering_prediction (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
    prediction_type_id UUID,
    predicted_date DATE,
    predicted_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    confidence DECIMAL,
    CONSTRAINT fk_watering_prediction_vessel FOREIGN KEY (vessel_id) REFERENCES vessel(id) ON DELETE CASCADE,
    CONSTRAINT fk_watering_prediction_type FOREIGN KEY (prediction_type_id) REFERENCES prediction_type(id) ON DELETE SET NULL
);

-- ============================================================================
-- 2. TIME-SERIES PARTITIONED TABLES (Managed via pg_partman)
-- ============================================================================

-- Zone Readings (Partitioned)
CREATE TABLE zone_reading (
    id UUID DEFAULT gen_random_uuid(),
    zone_id UUID NOT NULL,
    light INT,
    air_temp DECIMAL,
    air_humidity DECIMAL,
    recorded_at TIMESTAMP NOT NULL,
    PRIMARY KEY (id, recorded_at),
    CONSTRAINT fk_zone_reading_zone FOREIGN KEY (zone_id) REFERENCES zone(id) ON DELETE CASCADE
) PARTITION BY RANGE (recorded_at);

SELECT extensions.create_parent(
    p_parent_table => 'public.zone_reading',
    p_control => 'recorded_at',
    p_interval => '1 month',
    p_premake => 4
);

-- Vessel Readings (Partitioned)
CREATE TABLE vessel_reading (
    id UUID DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
    soil_moisture INT,
    soil_temp DECIMAL,
    reading_type VARCHAR(50),
    recorded_at TIMESTAMP NOT NULL,
    PRIMARY KEY (id, recorded_at),
    CONSTRAINT fk_vessel_reading_vessel FOREIGN KEY (vessel_id) REFERENCES vessel(id) ON DELETE CASCADE
) PARTITION BY RANGE (recorded_at);

SELECT extensions.create_parent(
    p_parent_table => 'public.vessel_reading',
    p_control => 'recorded_at',
    p_interval => '1 month',
    p_premake => 4
);

-- Climate Readings (Partitioned)
CREATE TABLE climate_reading (
    id UUID DEFAULT gen_random_uuid(),
    climate_id VARCHAR(30) NOT NULL,
    temp DECIMAL,
    humidity DECIMAL,
    recorded_at TIMESTAMP NOT NULL,
    PRIMARY KEY (id, recorded_at),
    CONSTRAINT fk_climate_reading_climate FOREIGN KEY (climate_id) REFERENCES climate(region_id) ON DELETE CASCADE
) PARTITION BY RANGE (recorded_at);

SELECT extensions.create_parent(
    p_parent_table => 'public.climate_reading',
    p_control => 'recorded_at',
    p_interval => '1 month',
    p_premake => 4
);

-- Hourly pg_partman Partition Maintenance Procedure
SELECT cron.schedule('pg_partman_maintenance', '@hourly', $$ CALL extensions.run_maintenance_proc(); $$);

-- ============================================================================
-- 3. INDEXING FOR PERFORMANCE (Eliminating Sequential Scans)
-- ============================================================================

-- Compound Time-Series Read Indexes
CREATE INDEX idx_zone_reading_zone_time ON zone_reading (zone_id, recorded_at DESC);
CREATE INDEX idx_vessel_reading_vessel_time ON vessel_reading (vessel_id, recorded_at DESC);
CREATE INDEX idx_climate_reading_climate_time ON climate_reading (climate_id, recorded_at DESC);

-- Foreign Key Indexes
CREATE INDEX idx_user_climate_id ON "user" (climate_id);
CREATE INDEX idx_zone_user_id ON zone (user_id);
CREATE INDEX idx_zone_sensor_zone_id ON zone_sensor (zone_id);
CREATE INDEX idx_vessel_zone_id ON vessel (zone_id);
CREATE INDEX idx_vessel_plant_id ON vessel (plant_id);
CREATE INDEX idx_plant_vessel_id ON plant (vessel_id);
CREATE INDEX idx_vessel_sensor_vessel_id ON vessel_sensor (vessel_id);
CREATE INDEX idx_watering_prediction_vessel_id ON watering_prediction (vessel_id);
CREATE INDEX idx_watering_prediction_vessel_time ON watering_prediction (vessel_id, predicted_at DESC);
CREATE INDEX idx_care_log_plant_id ON care_log (plant_id);
CREATE INDEX idx_alert_plant_id ON alert (plant_id);

-- ============================================================================
-- 4. AUTOMATED DATA RETENTION CLEANUP (Daily pg_cron Jobs)
-- ============================================================================

-- 1. Purge Care Logs older than 30 days
SELECT cron.schedule('cleanup_care_log', '0 0 * * *', $$
    DELETE FROM care_log WHERE logged_at < NOW() - INTERVAL '1 month';
$$);

-- 2. Purge Zone Readings dynamically per user's data retention setting (default 180 days)
SELECT cron.schedule('cleanup_zone_reading_retention', '0 0 * * *', $$
    DELETE FROM zone_reading zr
    USING zone z, "user" u
    WHERE zr.zone_id = z.id AND z.user_id = u.id 
    AND zr.recorded_at < NOW() - (COALESCE(u.data_retention_days, 180) * INTERVAL '1 day');
$$);

-- 3. Purge Vessel Readings dynamically per user's data retention setting (default 180 days)
SELECT cron.schedule('cleanup_vessel_reading_retention', '0 0 * * *', $$
    DELETE FROM vessel_reading vr
    USING vessel v, zone z, "user" u
    WHERE vr.vessel_id = v.id AND v.zone_id = z.id AND z.user_id = u.id 
    AND vr.recorded_at < NOW() - (COALESCE(u.data_retention_days, 180) * INTERVAL '1 day');
$$);

-- 4. Purge Climate Readings weather cache older than 6 months
SELECT cron.schedule('cleanup_climate_reading_6mo', '0 0 * * *', $$
    DELETE FROM climate_reading WHERE recorded_at < NOW() - INTERVAL '6 months';
$$);

-- ============================================================================
-- 5. ROW LEVEL SECURITY (Properly quoted for reserved 'user' keyword)
-- ============================================================================
ALTER TABLE "user" ENABLE ROW LEVEL SECURITY;

-- ============================================================================
-- 6. DEMO & CORE METROPOLITAN ZIP CODES SEED DATA
-- (Pre-seeded for instant demo registration; full 33,100 US zip codes in zip_code.csv)
-- ============================================================================
INSERT INTO zip_code (zip_code, latitude, longitude) VALUES
    ('02108', 42.35767, -71.06505),
    ('10001', 40.75061, -73.99716),
    ('10002', 40.71586, -73.98613),
    ('10003', 40.7318, -73.98911),
    ('10010', 40.73914, -73.98255),
    ('10011', 40.74187, -74.00052),
    ('10012', 40.72563, -73.99803),
    ('10016', 40.74517, -73.97834),
    ('10019', 40.7657, -73.98706),
    ('10021', 40.76939, -73.95871),
    ('10025', 40.79857, -73.96659),
    ('10301', 40.62846, -74.0962),
    ('10451', 40.82077, -73.92387),
    ('11101', 40.74671, -73.93893),
    ('11201', 40.69463, -73.98972),
    ('11211', 40.71244, -73.95299),
    ('11215', 40.6626, -73.98678),
    ('11217', 40.68259, -73.97928),
    ('11225', 40.66304, -73.95431),
    ('11231', 40.67766, -74.0047),
    ('11238', 40.67913, -73.96384),
    ('11375', 40.72092, -73.84611),
    ('11432', 40.71533, -73.79306),
    ('11501', 40.74634, -73.6389),
    ('11717', 40.78180, -73.23870),
    ('11790', 40.90681, -73.12758),
    ('14201', 42.89668, -78.88697),
    ('19102', 39.95289, -75.16548),
    ('20001', 38.91084, -77.0178),
    ('30301', 33.7488, -84.3877),
    ('33101', 25.7793, -80.19874),
    ('60601', 41.88526, -87.62194),
    ('75201', 32.7878, -96.79948),
    ('80202', 39.75193, -104.99776),
    ('90001', 33.97397, -118.24953),
    ('90210', 34.10103, -118.41476),
    ('94102', 37.7797, -122.41924),
    ('98101', 47.61129, -122.33454)
ON CONFLICT (zip_code) DO NOTHING;

-- Prediction Types Seed Data
INSERT INTO prediction_type (id, name) VALUES
    ('11111111-1111-1111-1111-111111111111', 'WATERING'),
    ('22222222-2222-2222-2222-222222222222', 'REPOTTING')
ON CONFLICT (id) DO NOTHING;

-- Care Action Types Seed Data
INSERT INTO care_action_type (id, name, description) VALUES
    ('33333333-3333-3333-3333-333333333333', 'WATERING', 'Water applied to vessel'),
    ('44444444-4444-4444-4444-444444444444', 'FERTILIZING', 'Nutrients or fertilizer added'),
    ('55555555-5555-5555-5555-555555555555', 'REPOTTING', 'Transferred to a new vessel'),
    ('66666666-6666-6666-6666-666666666666', 'PRUNING', 'Leaves or stems trimmed')
ON CONFLICT (id) DO NOTHING;

-- Alert Types Seed Data (must match AlertType enum in floracle-api)
INSERT INTO alert_type (id, name, severity, description) VALUES
    ('77777777-7777-7777-7777-777777777777', 'LOW_MOISTURE',         'WARNING',  'Soil moisture has fallen below minimum safe threshold'),
    ('88888888-8888-8888-8888-888888888888', 'HIGH_MOISTURE',        'MEDIUM',   'Soil is too wet — risk of root rot'),
    ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'RAPID_MOISTURE_DROP',  'MEDIUM',   'Soil moisture is dropping unusually fast'),
    ('99999999-9999-9999-9999-999999999999', 'LOW_LIGHT',            'INFO',     'Light exposure is inadequate for healthy growth'),
    ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'HIGH_LIGHT',           'MEDIUM',   'Too much direct light — risk of leaf burn'),
    ('cccccccc-cccc-cccc-cccc-cccccccccccc', 'LOW_TEMPERATURE',      'HIGH',     'Air temperature is too cold for this plant'),
    ('dddddddd-dddd-dddd-dddd-dddddddddddd', 'HIGH_TEMPERATURE',     'HIGH',     'Ambient or soil temperature exceeds survival limit'),
    ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', 'LOW_HUMIDITY',         'LOW',      'Air is too dry for this plant species'),
    ('ffffffff-ffff-ffff-ffff-ffffffffffff', 'HIGH_HUMIDITY',        'LOW',      'Air is too humid — risk of fungal disease'),
    ('00000000-0000-0000-0000-000000000001', 'SENSOR_OFFLINE',       'MEDIUM',   'No sensor readings received recently'),
    ('00000000-0000-0000-0000-000000000002', 'AI_HEALTH_ALERT',      'INFO',     'AI plant health analysis flagged a potential issue from photo')
ON CONFLICT (id) DO NOTHING;


-- ============================================================================
-- 7. HOUSE PLANT CATALOG SEED DATA (Curated 74 common species with care limits)
-- ============================================================================
-- Catalog plants for the local database. Generated by make-plant-ids.mjs
INSERT INTO plant
  (id, common_name, species, default_photo_url,
   moisture_min, moisture_max, temp_min, temp_max, light_min, light_max)
VALUES
('68c2436c-e4af-5532-9bea-bd5136ac9daa', 'Monstera', 'Monstera deliciosa', 'https://inaturalist-open-data.s3.amazonaws.com/photos/63451902/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('6efe8ccd-1abb-55c5-ad7e-23d3969a15db', 'Swiss cheese vine', 'Monstera adansonii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/46016117/small.jpg', 20, 60, 12, 30, 800, 20000),
('2aae8f71-1637-551c-8efd-362b732188e9', 'Golden pothos', 'Epipremnum aureum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/173606526/small.jpg', 20, 60, 12, 30, 800, 20000),
('d5787210-c8f5-5659-9d9d-f2d661f096bc', 'Heartleaf philodendron', 'Philodendron hederaceum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/335616661/small.jpg', 20, 60, 12, 30, 800, 20000),
('bd5446ff-b571-5e1c-bcbd-4b76032801d4', 'Philodendron gloriosum', 'Philodendron gloriosum', NULL, 25, 65, 15, 32, 2500, 30000),
('2301773d-ee98-5f39-8254-d3794c9ebb97', 'Split-leaf philodendron', 'Thaumatophyllum bipinnatifidum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/101068019/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('73fdf518-29e0-582e-bd87-885dec93dc36', 'Peace lily', 'Spathiphyllum wallisii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/173607911/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('ac1a08e6-82df-5642-bc7f-b9cf1148b3f3', 'Chinese evergreen', 'Aglaonema commutatum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/2449415/small.jpg', 25, 65, 15, 32, 2500, 30000),
('57f2ef74-a812-5a9e-a9fc-8d0ced33a44b', 'Dumb cane', 'Dieffenbachia seguine', 'https://inaturalist-open-data.s3.amazonaws.com/photos/242476361/small.jpg', 25, 65, 15, 32, 2500, 30000),
('eefb4475-3c9f-594e-9369-c2d9506ba274', 'Arrowhead plant', 'Syngonium podophyllum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/187584929/small.jpg', 20, 60, 12, 30, 800, 20000),
('c85efe6d-a3e1-5b77-ad9f-3e5b5d033b49', 'Anthurium', 'Anthurium andraeanum', NULL, 30, 65, 13, 28, 5000, 40000),
('7aa55ad5-0749-59a5-94c9-734bc4b54b6d', 'Elephant ear', 'Alocasia macrorrhizos', NULL, 25, 65, 15, 32, 2500, 30000),
('487c375e-b522-512e-99cc-0746b4ea3daf', 'Alocasia Amazonica', 'Alocasia lowii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/170726985/small.jpg', 25, 65, 15, 32, 2500, 30000),
('3bbfe708-6d82-5102-a011-0e1470db35f6', 'Taro', 'Colocasia esculenta', NULL, 25, 65, 15, 32, 2500, 30000),
('3fb78ce1-202c-5f70-805f-98e073a19abc', 'Caladium', 'Caladium bicolor', 'https://inaturalist-open-data.s3.amazonaws.com/photos/205975385/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('eb15dc14-3463-5ec2-8ea5-5105e6657c2b', 'ZZ plant', 'Zamioculcas zamiifolia', 'https://inaturalist-open-data.s3.amazonaws.com/photos/71025046/small.jpg', 10, 45, 10, 35, 500, 15000),
('81fed4d0-a5fa-58b3-987e-f239ec86bb11', 'Snake plant', 'Dracaena trifasciata', NULL, 10, 45, 10, 35, 500, 15000),
('51cd182b-a476-56dd-917a-7837c45aa2fb', 'Cast iron plant', 'Aspidistra elatior', NULL, 10, 45, 10, 35, 500, 15000),
('eaa56c8a-c995-55d2-9aa9-f6534ec1487a', 'Spider plant', 'Chlorophytum comosum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/559715472/small.jpg', 10, 45, 10, 35, 500, 15000),
('5100f026-14a4-551e-bd0c-747d5c29944d', 'Prayer plant', 'Maranta leuconeura', NULL, 25, 65, 15, 32, 2500, 30000),
('91615850-6ba4-503e-8755-91148e3c8543', 'Calathea orbifolia', 'Goeppertia orbifolia', 'https://inaturalist-open-data.s3.amazonaws.com/photos/205975491/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('922c0a58-4b3b-539d-b107-3d0a54021495', 'Rattlesnake plant', 'Goeppertia insignis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/20210365/small.jpg', 25, 65, 15, 32, 2500, 30000),
('7e14e7d5-1257-5598-9c4f-c5343de006f2', 'Zebra plant (Calathea)', 'Goeppertia zebrina', NULL, 25, 65, 15, 32, 2500, 30000),
('ac686e94-d180-57dc-b32b-117c6125718b', 'Stromanthe', 'Stromanthe sanguinea', NULL, 25, 65, 15, 32, 2500, 30000),
('740c3bbe-8be4-51ff-8c9b-daa435705d42', 'Never never plant', 'Ctenanthe setosa', NULL, 25, 65, 15, 32, 2500, 30000),
('6b5ef9ca-5906-53da-ae86-851648bcf79b', 'Nerve plant', 'Fittonia albivenis', NULL, 25, 65, 15, 32, 2500, 30000),
('ebf38c3f-824a-5e9e-ac44-fad842cf1a5d', 'Polka dot plant', 'Hypoestes phyllostachya', 'https://inaturalist-open-data.s3.amazonaws.com/photos/245086257/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('cf864f46-9852-51fe-8c5d-7b53c04a9179', 'Coleus', 'Coleus scutellarioides', 'https://inaturalist-open-data.s3.amazonaws.com/photos/198629285/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('49c29fe5-658d-5dbe-9dc4-5f316a4dc24a', 'Chinese money plant', 'Pilea peperomioides', NULL, 25, 65, 15, 32, 2500, 30000),
('a661e195-c78b-5eb9-8116-83340ff33515', 'Watermelon peperomia', 'Peperomia argyreia', 'https://inaturalist-open-data.s3.amazonaws.com/photos/61286851/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('b9374bfc-6f1f-52c4-88b1-67249f81b2d3', 'Baby rubber plant', 'Peperomia obtusifolia', NULL, 25, 65, 15, 32, 2500, 30000),
('c4de5ee2-c2b7-5532-ae61-ff2a2d4383a9', 'Radiator plant', 'Peperomia caperata', NULL, 25, 65, 15, 32, 2500, 30000),
('52247235-6dc4-5709-99b6-bf0bf13b646d', 'Sensitive plant', 'Mimosa pudica', 'https://inaturalist-open-data.s3.amazonaws.com/photos/58693887/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('96304eb9-468c-52b7-bdbc-4272e9ad436d', 'Purple shamrock', 'Oxalis triangularis', NULL, 25, 65, 15, 32, 2500, 30000),
('2955afaa-ab81-54d8-a2fe-420119760af6', 'Strawberry begonia', 'Saxifraga stolonifera', NULL, 25, 65, 15, 32, 2500, 30000),
('a6eb9131-4db1-55ef-a203-f0bec3f30a3a', 'Baby''s tears', 'Soleirolia soleirolii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/168200772/small.jpg', 25, 65, 15, 32, 2500, 30000),
('2fd9cf8b-04d5-51c8-96b1-6dad75def40d', 'Spike moss', 'Selaginella kraussiana', 'https://inaturalist-open-data.s3.amazonaws.com/photos/110847796/small.jpeg', 40, 75, 12, 28, 1000, 12000),
('6a312c40-1af9-5d6b-9fa0-348730810ddf', 'Moses-in-the-cradle', 'Tradescantia spathacea', 'https://inaturalist-open-data.s3.amazonaws.com/photos/175474740/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('06000407-56e9-5f90-bb38-f4db33e62bb6', 'Ti plant', 'Cordyline fruticosa', 'https://inaturalist-open-data.s3.amazonaws.com/photos/56700070/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('051a6b2a-49ee-59d6-8077-e4b6df090534', 'Bird of paradise', 'Strelitzia reginae', 'https://inaturalist-open-data.s3.amazonaws.com/photos/375653805/small.jpg', 25, 65, 15, 32, 2500, 30000),
('2635c733-e1e5-5a78-be33-cf1a06e87e01', 'White bird of paradise', 'Strelitzia nicolai', NULL, 25, 65, 15, 32, 2500, 30000),
('e0b3f6e7-4e6c-5cdd-a103-65f8dccf8a0c', 'Dwarf banana', 'Musa acuminata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/97218303/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('1ba93891-f2af-595e-9b4a-cfc8aba6f611', 'Pineapple', 'Ananas comosus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/179291263/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('1f114bac-cb1d-52b3-943e-89e32cf81808', 'Guzmania', 'Guzmania lingulata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/60714832/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('174e4e02-1bb4-54b1-958a-6e2fa1516af3', 'Urn plant', 'Aechmea fasciata', NULL, 25, 65, 15, 32, 2500, 30000),
('e8cc0fa9-1ebd-5752-b1ec-27a68273842e', 'Air plant', 'Tillandsia ionantha', 'https://inaturalist-open-data.s3.amazonaws.com/photos/252260843/small.jpeg', 25, 65, 15, 32, 2500, 30000),
('92920c7c-ddad-59e0-a032-8cf1c4cfe05c', 'Boston fern', 'Nephrolepis exaltata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/239922994/small.jpg', 40, 75, 12, 28, 1000, 12000),
('12f295d1-87f2-5f64-af28-cbc4df621133', 'Kimberly queen fern', 'Nephrolepis obliterata', NULL, 40, 75, 12, 28, 1000, 12000),
('70e8e23b-4749-5af4-8116-a9ea00284419', 'Bird''s nest fern', 'Asplenium nidus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/296676724/small.jpeg', 40, 75, 12, 28, 1000, 12000),
('9458a486-b0f9-5373-8636-88240b3e43d3', 'Maidenhair fern', 'Adiantum raddianum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/7305671/small.jpg', 40, 75, 12, 28, 1000, 12000),
('7236fe1c-df85-53d1-9176-e4fe2203340f', 'Staghorn fern', 'Platycerium bifurcatum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/322960815/small.jpeg', 40, 75, 12, 28, 1000, 12000),
('bf5e2582-35cd-5d3d-8480-92884e6b5ac5', 'Button fern', 'Pellaea rotundifolia', 'https://inaturalist-open-data.s3.amazonaws.com/photos/51870038/small.jpg', 40, 75, 12, 28, 1000, 12000),
('60a6236a-b449-5ffa-ab65-af35b5933379', 'Rabbit''s foot fern', 'Davallia fejeensis', NULL, 40, 75, 12, 28, 1000, 12000),
('e5c8713e-8cf9-5877-8c1f-61f588ca6c08', 'Ribbon fern', 'Pteris cretica', 'https://inaturalist-open-data.s3.amazonaws.com/photos/252224320/small.jpeg', 40, 75, 12, 28, 1000, 12000),
('a7212e14-3a00-5e3d-8a3c-1342015b52ca', 'Asparagus fern', 'Asparagus setaceus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/31982632/small.jpg', 40, 75, 12, 28, 1000, 12000),
('f5f0e294-b80c-59d1-912e-67b8712fc8fd', 'Foxtail fern', 'Asparagus densiflorus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/15087224/small.jpg', 40, 75, 12, 28, 1000, 12000),
('295792dc-af1d-599d-9046-ceb1db2741d3', 'English ivy', 'Hedera helix', 'https://inaturalist-open-data.s3.amazonaws.com/photos/38428455/small.jpeg', 20, 60, 12, 30, 800, 20000),
('a2ea85a2-7802-5572-91a8-c35b83833838', 'Wandering jew', 'Tradescantia zebrina', 'https://inaturalist-open-data.s3.amazonaws.com/photos/248349882/small.jpeg', 20, 60, 12, 30, 800, 20000),
('d9671f11-b438-56c9-87ca-b388aa8364c6', 'Purple heart', 'Tradescantia pallida', NULL, 20, 60, 12, 30, 800, 20000),
('f3f85065-a4d2-5e08-afb4-eeb7bd6f8652', 'Wax plant', 'Hoya carnosa', 'https://inaturalist-open-data.s3.amazonaws.com/photos/165589748/small.jpeg', 20, 60, 12, 30, 800, 20000),
('ae1d7bc7-b207-5dd6-b067-cb4b38ae4789', 'Sweetheart hoya', 'Hoya kerrii', NULL, 20, 60, 12, 30, 800, 20000),
('38288943-b03c-5abe-a055-80b3bea071a2', 'Swedish ivy', 'Plectranthus verticillatus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/44640348/small.jpg', 20, 60, 12, 30, 800, 20000),
('56a90945-e4f5-50af-b867-1cabe8660029', 'Creeping fig', 'Ficus pumila', NULL, 20, 60, 12, 30, 800, 20000),
('cf43fd3e-5253-5277-95c7-c9d3d7e44f84', 'Grape ivy', 'Cissus rhombifolia', 'https://inaturalist-open-data.s3.amazonaws.com/photos/10643525/small.jpg', 20, 60, 12, 30, 800, 20000),
('cb7af65d-f7a9-5b3d-8cf5-af9d849b44e7', 'Kangaroo vine', 'Cissus antarctica', 'https://inaturalist-open-data.s3.amazonaws.com/photos/9061242/small.jpg', 20, 60, 12, 30, 800, 20000),
('d2414fd0-d7a9-5117-ad5a-ba5bb314354e', 'String of hearts', 'Ceropegia woodii', NULL, 5, 30, 10, 35, 10000, 60000),
('1fe70f74-441a-54b9-b8e2-aab0861e0362', 'Mistletoe cactus', 'Rhipsalis baccifera', 'https://inaturalist-open-data.s3.amazonaws.com/photos/329117839/small.jpeg', 20, 60, 12, 30, 800, 20000),
('3503352c-2601-5eb2-8fa9-c69a6b4d3a71', 'String of pearls', 'Curio rowleyanus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/16031262/small.jpg', 5, 30, 10, 35, 10000, 60000),
('eabd5b17-c6e4-5ace-b5bd-443f7bb865a3', 'String of bananas', 'Curio radicans', 'https://inaturalist-open-data.s3.amazonaws.com/photos/15099838/small.jpg', 5, 30, 10, 35, 10000, 60000),
('00135d3a-55c1-5f01-9bda-0c92c3851530', 'Burro''s tail', 'Sedum morganianum', NULL, 5, 30, 10, 35, 10000, 60000),
('a0922a76-21b3-54cf-9760-e1a1ded6cda1', 'Jade plant', 'Crassula ovata', NULL, 5, 30, 10, 35, 10000, 60000),
('1b039e69-0f9a-5bd0-9492-c667c781f67e', 'Aloe vera', 'Aloe vera', 'https://inaturalist-open-data.s3.amazonaws.com/photos/340224811/small.jpg', 5, 30, 10, 35, 10000, 60000),
('5ceb1b80-3ef6-547e-b663-fd5f0bbf1375', 'Lace aloe', 'Aristaloe aristata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/379319446/small.jpeg', 5, 30, 10, 35, 10000, 60000),
('6d2dffc6-027e-57c3-a8ab-6cbddf7256ed', 'Zebra haworthia', 'Haworthiopsis attenuata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/133586877/small.jpg', 5, 30, 10, 35, 10000, 60000),
('0b21b3e6-2920-5a66-8f52-cd41cdbc9828', 'Echeveria', 'Echeveria elegans', 'https://inaturalist-open-data.s3.amazonaws.com/photos/528326784/small.jpg', 5, 30, 10, 35, 10000, 60000),
('e3306d92-e40b-55dc-9856-4c25f7132498', 'Hens and chicks', 'Sempervivum tectorum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/314326755/small.jpg', 5, 30, 10, 35, 10000, 60000),
('d32e2fb8-f9c0-54ff-9549-74368524779c', 'Panda plant', 'Kalanchoe tomentosa', 'https://inaturalist-open-data.s3.amazonaws.com/photos/18162568/small.jpg', 5, 30, 10, 35, 10000, 60000),
('62900b6b-cdb5-50f8-a30e-f7e263ec87aa', 'Mother of thousands', 'Kalanchoe daigremontiana', 'https://inaturalist-open-data.s3.amazonaws.com/photos/65542933/small.jpg', 5, 30, 10, 35, 10000, 60000),
('f72edd16-74b4-5bae-8bd3-75a2b0f67b6c', 'Flaming Katy', 'Kalanchoe blossfeldiana', NULL, 5, 30, 10, 35, 10000, 60000),
('9e922be6-d302-5269-98d5-cb18c3905353', 'Ghost plant', 'Graptopetalum paraguayense', 'https://inaturalist-open-data.s3.amazonaws.com/photos/14171789/small.jpg', 5, 30, 10, 35, 10000, 60000),
('4f73327e-a900-58db-bee8-27a6a5822183', 'Tree aeonium', 'Aeonium arboreum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/60179112/small.jpg', 5, 30, 10, 35, 10000, 60000),
('f8402e6e-d231-5a39-ab8a-71a1e5db09e1', 'Moonstones', 'Pachyphytum oviferum', NULL, 5, 30, 10, 35, 10000, 60000),
('a45d678d-8ad8-5b31-9054-ca03dfd86779', 'Gasteria', 'Gasteria carinata', NULL, 5, 30, 10, 35, 10000, 60000),
('743361e9-8adf-555c-945f-465647520519', 'African spear', 'Dracaena angolensis', NULL, 10, 45, 10, 35, 500, 15000),
('b192ebfe-53e1-50b2-b6de-2fde3fb95438', 'Living stones', 'Lithops pseudotruncatella', NULL, 5, 30, 10, 35, 10000, 60000),
('afcae962-0ea8-565d-9f6c-babc9554713b', 'Pencil cactus', 'Euphorbia tirucalli', 'https://inaturalist-open-data.s3.amazonaws.com/photos/55781171/small.jpg', 5, 30, 10, 35, 10000, 60000),
('198d98b5-dae7-5da7-8f85-8dad9c56c9eb', 'Crown of thorns', 'Euphorbia milii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/297178622/small.jpeg', 5, 30, 10, 35, 10000, 60000),
('06051db9-aa1f-52d8-b353-d9c4406c2188', 'African milk tree', 'Euphorbia trigona', 'https://inaturalist-open-data.s3.amazonaws.com/photos/124102325/small.jpeg', 5, 30, 10, 35, 10000, 60000),
('fc1cd635-825e-5f7c-9112-c179b3b6ac04', 'Ponytail palm', 'Beaucarnea recurvata', NULL, 5, 30, 10, 35, 10000, 60000),
('e52b5d07-b9c4-5fff-9089-4f5911e2891e', 'Madagascar palm', 'Pachypodium lamerei', NULL, 5, 30, 10, 35, 10000, 60000),
('be030b18-510d-543e-a82a-8d79c6a1e8da', 'Desert rose', 'Adenium obesum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/30244982/small.jpg', 5, 30, 10, 35, 10000, 60000),
('f67c72ca-de48-53a5-a8f6-a83951c60879', 'Century plant', 'Agave americana', 'https://inaturalist-open-data.s3.amazonaws.com/photos/31417496/small.jpeg', 5, 30, 10, 35, 10000, 60000),
('4e000f6d-fc1f-5afb-a263-7e2507425e10', 'Golden barrel cactus', 'Kroenleinia grusonii', NULL, 5, 25, 10, 38, 15000, 70000),
('8bd247f9-43df-5a52-8dbf-12a9c7c51601', 'Bunny ears cactus', 'Opuntia microdasys', 'https://inaturalist-open-data.s3.amazonaws.com/photos/11888385/small.jpg', 5, 25, 10, 38, 15000, 70000),
('0e97110f-c23a-56f6-8db8-cbd068de3cb4', 'Prickly pear', 'Opuntia ficus-indica', 'https://inaturalist-open-data.s3.amazonaws.com/photos/24505898/small.jpeg', 5, 25, 10, 38, 15000, 70000),
('a7dd554e-c084-5790-b62a-9fed975b63c5', 'Moon cactus', 'Gymnocalycium mihanovichii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/182656009/small.jpeg', 5, 25, 10, 38, 15000, 70000),
('f2e7d717-7119-5cdc-8518-2f8f28feaf96', 'Old man cactus', 'Cephalocereus senilis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/11889360/small.jpg', 5, 25, 10, 38, 15000, 70000),
('20742dd7-ea8e-574b-a226-924669692a3f', 'Peruvian apple cactus', 'Cereus repandus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/47343249/small.jpeg', 5, 25, 10, 38, 15000, 70000),
('1bd44572-a4b6-5e4b-86b9-995696c8f220', 'Mexican fence post cactus', 'Pachycereus marginatus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/223590/small.jpg', 5, 25, 10, 38, 15000, 70000),
('ddde7cfb-1815-5d50-90ca-c9856e72f897', 'Saguaro', 'Carnegiea gigantea', NULL, 5, 25, 10, 38, 15000, 70000),
('fe727b8c-52b4-5f3f-8013-0d9dfffa214b', 'Fairy castle cactus', 'Acanthocereus tetragonus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/4853738/small.jpeg', 5, 25, 10, 38, 15000, 70000),
('5969eb47-4b7b-52df-8ab5-e3f038027cbc', 'Christmas cactus', 'Schlumbergera truncata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/287978242/small.jpg', 30, 65, 13, 28, 5000, 40000),
('6eccadff-4d4a-5bb9-9d16-2d43ef3ab785', 'Easter cactus', 'Hatiora gaertneri', 'https://inaturalist-open-data.s3.amazonaws.com/photos/288957228/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('528f351a-43cd-5a87-877e-86c7a07677d8', 'Areca palm', 'Dypsis lutescens', NULL, 25, 60, 13, 32, 5000, 30000),
('76f6fc00-043c-5c44-88f0-0107de08295f', 'Parlor palm', 'Chamaedorea elegans', 'https://inaturalist-open-data.s3.amazonaws.com/photos/9273728/small.jpg', 25, 60, 13, 32, 5000, 30000),
('0f93861d-d314-56c0-94c9-08aae950833a', 'Kentia palm', 'Howea forsteriana', 'https://inaturalist-open-data.s3.amazonaws.com/photos/125619708/small.jpg', 25, 60, 13, 32, 5000, 30000),
('723b0f0a-8a16-5975-ab6c-e9c45d1ee68f', 'Sago palm', 'Cycas revoluta', 'https://inaturalist-open-data.s3.amazonaws.com/photos/257697638/small.jpeg', 25, 60, 13, 32, 5000, 30000),
('ae78f87c-6753-58ea-9475-a7171c7ec277', 'Majesty palm', 'Ravenea rivularis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/53415722/small.jpg', 25, 60, 13, 32, 5000, 30000),
('bbceaaab-2f85-5e44-96e2-c63766654f28', 'Lady palm', 'Rhapis excelsa', NULL, 25, 60, 13, 32, 5000, 30000),
('6064cc65-a8d7-5910-abaa-be85233efc3f', 'Fishtail palm', 'Caryota mitis', NULL, 25, 60, 13, 32, 5000, 30000),
('83f97fe9-25ca-5854-bd99-40f9bb763c82', 'Cat palm', 'Chamaedorea cataractarum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/96365461/small.jpeg', 25, 60, 13, 32, 5000, 30000),
('5825baee-dcc7-57f7-b135-931b593d0608', 'Pygmy date palm', 'Phoenix roebelenii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/91334656/small.jpg', 25, 60, 13, 32, 5000, 30000),
('1dc000b8-b8b3-58f1-b247-149936955e0c', 'Rubber plant', 'Ficus elastica', 'https://inaturalist-open-data.s3.amazonaws.com/photos/192123334/small.jpg', 25, 60, 13, 30, 5000, 40000),
('943abe4a-1281-55cf-9a65-684c7d8b3bea', 'Fiddle-leaf fig', 'Ficus lyrata', NULL, 25, 60, 13, 30, 5000, 40000),
('1560a0be-7ca7-5170-99d7-f1dfa2649952', 'Weeping fig', 'Ficus benjamina', 'https://inaturalist-open-data.s3.amazonaws.com/photos/68686046/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('75e88a8f-9515-5d64-87ca-821015834f05', 'Ginseng ficus', 'Ficus microcarpa', 'https://inaturalist-open-data.s3.amazonaws.com/photos/59896114/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('40407202-a79a-53d4-a5f0-0827389b963f', 'Dragon tree', 'Dracaena marginata', NULL, 25, 60, 13, 30, 5000, 40000),
('46c62b3b-78c9-54d2-a193-77fca0ef0100', 'Corn plant', 'Dracaena fragrans', 'https://inaturalist-open-data.s3.amazonaws.com/photos/108674188/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('11534aae-3c27-5b36-a8d9-46ba4134a488', 'Song of India', 'Dracaena reflexa', NULL, 25, 60, 13, 30, 5000, 40000),
('354fff46-f4e6-5af1-8431-11201ffc6398', 'Lucky bamboo', 'Dracaena braunii', NULL, 10, 45, 10, 35, 500, 15000),
('d05e8589-b9da-5b38-ab74-d15fba5b1f0d', 'Money tree', 'Pachira aquatica', 'https://inaturalist-open-data.s3.amazonaws.com/photos/8981398/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('b2ef8dc6-cda1-521d-b072-e17e49538125', 'Umbrella plant', 'Schefflera arboricola', 'https://inaturalist-open-data.s3.amazonaws.com/photos/290716102/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('3b56041e-c8a2-549e-8de9-d53afb74ec82', 'Octopus tree', 'Schefflera actinophylla', 'https://inaturalist-open-data.s3.amazonaws.com/photos/311580126/small.jpg', 25, 60, 13, 30, 5000, 40000),
('d3630157-680e-5bad-bfe7-b3b96f98549b', 'Croton', 'Codiaeum variegatum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/105562/small.jpg', 25, 60, 13, 30, 5000, 40000),
('67326e06-e3e6-5026-8663-6f0c5c463857', 'Spineless yucca', 'Yucca gigantea', 'https://inaturalist-open-data.s3.amazonaws.com/photos/63924844/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('cbdad11c-8cbd-52cd-8ed4-80fb76a2f6fc', 'Norfolk Island pine', 'Araucaria heterophylla', 'https://inaturalist-open-data.s3.amazonaws.com/photos/250438081/small.jpg', 25, 60, 13, 30, 5000, 40000),
('c3a74c32-0f40-54ba-9599-f6f772ce7569', 'Japanese aralia', 'Fatsia japonica', 'https://inaturalist-open-data.s3.amazonaws.com/photos/1201141/small.', 25, 60, 13, 30, 5000, 40000),
('2d016f21-bd94-5528-b07b-33e1e791be6a', 'Lemon tree', 'Citrus limon', 'https://inaturalist-open-data.s3.amazonaws.com/photos/155601064/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('1390d2e7-af76-5e4b-853f-0c4dd784cf00', 'Calamondin orange', 'Citrus microcarpa', 'https://inaturalist-open-data.s3.amazonaws.com/photos/78191/small.jpg', 25, 60, 13, 30, 5000, 40000),
('80fb3c94-951b-5520-b0b3-ec5e94f381c4', 'Olive tree', 'Olea europaea', 'https://inaturalist-open-data.s3.amazonaws.com/photos/95624108/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('ea6d3eb2-f21f-50dc-9cac-42e65ad17d7d', 'Bay laurel', 'Laurus nobilis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/150103947/small.jpg', 25, 60, 13, 30, 5000, 40000),
('5418aff9-ecfe-53c4-b9c2-0ac15b328fac', 'Phalaenopsis orchid', 'Phalaenopsis amabilis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/149339720/small.jpg', 30, 65, 13, 28, 5000, 40000),
('dc2f2d01-18e7-532a-b09c-ed7350a012db', 'African violet', 'Streptocarpus ionanthus', NULL, 30, 65, 13, 28, 5000, 40000),
('d1354b86-5813-56c3-bfd0-48c165cec88e', 'Rex begonia', 'Begonia rex', 'https://inaturalist-open-data.s3.amazonaws.com/photos/29233978/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('dc17aa2a-e0d3-52c9-8360-a80e9986128d', 'Wax begonia', 'Begonia cucullata', NULL, 30, 65, 13, 28, 5000, 40000),
('3e0d6728-110f-5b41-af97-862464316ead', 'Cyclamen', 'Cyclamen persicum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/113355560/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('a762db68-c572-5837-a597-1beabddbfa1b', 'Geranium', 'Pelargonium zonale', 'https://inaturalist-open-data.s3.amazonaws.com/photos/70283020/small.jpg', 30, 65, 13, 28, 5000, 40000),
('cc07196c-2881-5bed-8e0b-d08180a6d8f2', 'Poinsettia', 'Euphorbia pulcherrima', 'https://inaturalist-open-data.s3.amazonaws.com/photos/467993798/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('f24015bc-2a41-579f-b90d-dddd013a4586', 'Amaryllis', 'Hippeastrum puniceum', NULL, 30, 65, 13, 28, 5000, 40000),
('8eeba298-1312-53cd-bd04-7ad2c2bef412', 'Hibiscus', 'Hibiscus rosa-sinensis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/247841269/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('0488e770-6e27-527c-bc1b-2111f0bafd7b', 'Gardenia', 'Gardenia jasminoides', 'https://inaturalist-open-data.s3.amazonaws.com/photos/430635084/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('1cb325ef-2ad1-5ae2-be49-1471fdc46bcd', 'Jasmine', 'Jasminum polyanthum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/40081250/small.jpg', 30, 65, 13, 28, 5000, 40000),
('f79db4af-de6d-5f8f-9ca1-1211fe85d8bb', 'Camellia', 'Camellia japonica', NULL, 30, 65, 13, 28, 5000, 40000),
('3da61a83-c0c3-55a0-a6f1-ce414ad97891', 'Azalea', 'Rhododendron simsii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/169637968/small.jpg', 30, 65, 13, 28, 5000, 40000),
('89ffc2e6-d490-5c8b-a92a-15eac9534638', 'Rose', 'Rosa chinensis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/675281781/small.jpg', 30, 65, 13, 28, 5000, 40000),
('0300a75e-c97d-55e0-914e-7a828c7ae8b7', 'Lavender', 'Lavandula angustifolia', 'https://inaturalist-open-data.s3.amazonaws.com/photos/2697772/small.jpg', 30, 65, 13, 28, 5000, 40000),
('09701b3a-c777-50af-9c2c-6797255b5592', 'Sunflower', 'Helianthus annuus', NULL, 30, 65, 13, 28, 5000, 40000),
('5b524dc1-2b5b-5bd3-b9e2-ccca756c6808', 'Marigold', 'Tagetes erecta', NULL, 30, 65, 13, 28, 5000, 40000),
('e8e0bed8-51d5-58cb-b7d2-ddf28855720f', 'Petunia', 'Petunia axillaris', 'https://inaturalist-open-data.s3.amazonaws.com/photos/14020457/small.jpg', 30, 65, 13, 28, 5000, 40000),
('50144803-73ba-582e-9d67-a221f1d9416a', 'Pansy', 'Viola tricolor', NULL, 30, 65, 13, 28, 5000, 40000),
('aee6adcc-d701-5f26-8d7e-c91f2a546c82', 'Zinnia', 'Zinnia elegans', 'https://inaturalist-open-data.s3.amazonaws.com/photos/8043505/small.jpg', 30, 65, 13, 28, 5000, 40000),
('a6532b05-4d20-5f5c-9d6c-7ac95c0c1ca6', 'Impatiens', 'Impatiens walleriana', 'https://inaturalist-open-data.s3.amazonaws.com/photos/53772972/small.jpg', 30, 65, 13, 28, 5000, 40000),
('1fed15cc-79fa-5523-bdf0-cb9ed8581fb2', 'Tiger lily', 'Lilium lancifolium', NULL, 30, 65, 13, 28, 5000, 40000),
('751f46b1-c587-599c-9d4a-d269bba8b59b', 'Tulip', 'Tulipa gesneriana', 'https://inaturalist-open-data.s3.amazonaws.com/photos/275165315/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('65254f68-c28e-5270-8f63-74928fc11d2e', 'Daffodil', 'Narcissus pseudonarcissus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/63617588/small.jpg', 30, 65, 13, 28, 5000, 40000),
('0dec4584-617f-5ba0-b7e5-4a227325b388', 'Hydrangea', 'Hydrangea macrophylla', 'https://inaturalist-open-data.s3.amazonaws.com/photos/31091656/small.jpg', 30, 65, 13, 28, 5000, 40000),
('658594ed-25d5-5214-b221-d2455ffc0325', 'Peony', 'Paeonia lactiflora', 'https://inaturalist-open-data.s3.amazonaws.com/photos/369919237/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('d96e120e-ae58-5d0a-a18c-99f400aca2dd', 'Hosta', 'Hosta plantaginea', NULL, 30, 65, 13, 28, 5000, 40000),
('39a071a3-16ce-501c-8f45-0b2970e0eecb', 'Basil', 'Ocimum basilicum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/110372064/small.jpeg', 30, 60, 10, 30, 15000, 60000),
('452ee7c1-40dc-5c79-8262-4cf48163fa9b', 'Spearmint', 'Mentha spicata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/1186004/small.jpg', 30, 60, 10, 30, 15000, 60000),
('4e950d18-bca0-5883-b884-94a012c1d4e1', 'Rosemary', 'Salvia rosmarinus', NULL, 30, 60, 10, 30, 15000, 60000),
('cc654207-c862-52a2-b15d-ff233465ec3e', 'Thyme', 'Thymus vulgaris', 'https://inaturalist-open-data.s3.amazonaws.com/photos/117258098/small.jpeg', 30, 60, 10, 30, 15000, 60000),
('0f0eac45-716c-598e-accc-753f7539ac33', 'Parsley', 'Petroselinum crispum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/248210121/small.jpeg', 30, 60, 10, 30, 15000, 60000),
('77928bce-821b-518a-8894-a45bd18eb173', 'Cilantro', 'Coriandrum sativum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/30423712/small.jpeg', 30, 60, 10, 30, 15000, 60000),
('c0202beb-1692-5187-a861-f6bcc8411f2b', 'Chives', 'Allium schoenoprasum', 'https://inaturalist-open-data.s3.amazonaws.com/photos/318351436/small.jpg', 30, 60, 10, 30, 15000, 60000),
('9177e570-2d33-5b29-89dc-008b20630238', 'Oregano', 'Origanum vulgare', 'https://inaturalist-open-data.s3.amazonaws.com/photos/339380326/small.jpeg', 30, 60, 10, 30, 15000, 60000),
('2ee1b394-1f0a-5dae-8bee-2b9a5dbd2770', 'Sage', 'Salvia officinalis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/334183965/small.jpeg', 30, 60, 10, 30, 15000, 60000),
('236cabe4-d615-525e-9bfa-2111ab789134', 'Dill', 'Anethum graveolens', 'https://inaturalist-open-data.s3.amazonaws.com/photos/541962362/small.jpg', 30, 60, 10, 30, 15000, 60000),
('8004546b-8bce-5855-a740-980debac3db5', 'Lemon balm', 'Melissa officinalis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/115806500/small.jpeg', 30, 60, 10, 30, 15000, 60000),
('74290f0f-d588-5107-83cc-c4d55afc621e', 'Lemongrass', 'Cymbopogon citratus', NULL, 30, 60, 10, 30, 15000, 60000),
('400f53bc-0d69-5fcb-9608-7835f6f987e4', 'Tarragon', 'Artemisia dracunculus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/84568291/small.jpg', 30, 60, 10, 30, 15000, 60000),
('3f2a712a-7bd0-5146-a6d4-89ec42adf6d7', 'Tomato', 'Solanum lycopersicum', NULL, 40, 75, 12, 35, 30000, 100000),
('6b69a7d1-3720-59cf-be44-1410bac838a1', 'Bell pepper', 'Capsicum annuum', NULL, 40, 75, 12, 35, 30000, 100000),
('c70937c8-e1be-57b5-ab2b-a80ab3edde2b', 'Strawberry', 'Fragaria ananassa', 'https://inaturalist-open-data.s3.amazonaws.com/photos/47851000/small.jpg', 40, 75, 12, 35, 30000, 100000),
('f54f2b47-f359-5ae1-83ab-a05b4286d954', 'Lettuce', 'Lactuca sativa', 'https://inaturalist-open-data.s3.amazonaws.com/photos/102086345/small.jpg', 40, 75, 12, 35, 30000, 100000),
('d5b3d08a-7336-5f03-9bab-0eaec7e52d94', 'Spinach', 'Spinacia oleracea', 'https://inaturalist-open-data.s3.amazonaws.com/photos/559497946/small.jpg', 40, 75, 12, 35, 30000, 100000),
('b8472129-41f1-55a1-acf0-5504db0239ed', 'Cucumber', 'Cucumis sativus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/346972380/small.jpg', 40, 75, 12, 35, 30000, 100000),
('9f85f9ca-0af0-5314-8327-51a3291d328c', 'Kale', 'Brassica oleracea', 'https://inaturalist-open-data.s3.amazonaws.com/photos/58686898/small.jpg', 40, 75, 12, 35, 30000, 100000),
('b57d3169-f1c8-5cbc-ad0d-e3747c4b590a', 'Radish', 'Raphanus sativus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/62230932/small.jpeg', 40, 75, 12, 35, 30000, 100000),
('d4ec8bce-29a0-5558-859b-c5bd316bbb12', 'Carrot', 'Daucus carota', 'https://inaturalist-open-data.s3.amazonaws.com/photos/115648219/small.jpeg', 40, 75, 12, 35, 30000, 100000),
('fb22e5f3-561c-5233-a7eb-1571ba96795f', 'Venus flytrap', 'Dionaea muscipula', 'https://inaturalist-open-data.s3.amazonaws.com/photos/108567955/small.jpg', 60, 90, 5, 35, 20000, 80000),
('d0d98809-c405-522b-980c-b2d796a5139b', 'Tropical pitcher plant', 'Nepenthes alata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/77779/small.jpg', 60, 90, 5, 35, 20000, 80000),
('71db8cc9-52e8-5031-8850-2676f806621f', 'Cape sundew', 'Drosera capensis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/16028472/small.jpg', 60, 90, 5, 35, 20000, 80000),
('c6153272-0208-5399-83ab-d118cb468ae3', 'Cooper''s haworthia', 'Haworthia cooperi', 'https://inaturalist-open-data.s3.amazonaws.com/photos/19058399/small.jpeg', 5, 30, 10, 35, 10000, 60000),
('c4a50cb8-c7f5-50dd-8c27-1c3b49d5a0a4', 'Jelly bean plant', 'Sedum rubrotinctum', NULL, 5, 30, 10, 35, 10000, 60000),
('3922b4b8-8231-5ec4-898c-8a559a968416', 'String of buttons', 'Crassula perforata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/15819431/small.jpg', 5, 30, 10, 35, 10000, 60000),
('ac0d905b-e528-5367-b8fd-8388caace65d', 'Paddle plant', 'Kalanchoe luciae', 'https://inaturalist-open-data.s3.amazonaws.com/photos/32905557/small.jpeg', 5, 30, 10, 35, 10000, 60000),
('e8e17e3e-576f-5418-8b56-a40d9f14f4ae', 'Small-leaf spiderwort', 'Tradescantia fluminensis', 'https://inaturalist-open-data.s3.amazonaws.com/photos/359669695/small.jpeg', 20, 60, 12, 30, 800, 20000),
('9105536f-317d-582c-9b87-2d384d91e14b', 'Turtle vine', 'Callisia repens', NULL, 20, 60, 12, 30, 800, 20000),
('f4ceff05-0bcf-52f7-b9e5-989dbeeed2ea', 'Aluminum plant', 'Pilea cadierei', NULL, 25, 65, 15, 32, 2500, 30000),
('5790e474-9170-5bc4-9cf8-1c2d637283a1', 'Friendship plant', 'Pilea involucrata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/585103667/small.jpg', 25, 65, 15, 32, 2500, 30000),
('c20d3a98-89cf-518c-baa6-885ee9053b43', 'Polka dot begonia', 'Begonia maculata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/463824756/small.jpg', 30, 65, 13, 28, 5000, 40000),
('38e3c176-40df-584a-96c2-1c9277733fc1', 'Flame violet', 'Episcia cupreata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/722759/small.jpg', 30, 65, 13, 28, 5000, 40000),
('c8f72d80-e858-5fd6-85c1-699ac0131f23', 'Cape primrose', 'Streptocarpus rexii', 'https://inaturalist-open-data.s3.amazonaws.com/photos/133574906/small.jpeg', 30, 65, 13, 28, 5000, 40000),
('0f11fb3b-568c-5b96-a388-0a20645456fa', 'Blushing philodendron', 'Philodendron erubescens', 'https://inaturalist-open-data.s3.amazonaws.com/photos/576207245/small.jpg', 25, 65, 15, 32, 2500, 30000),
('820f3d76-83b9-554e-8130-3f1638f46f2e', 'Satin pothos', 'Scindapsus pictus', 'https://inaturalist-open-data.s3.amazonaws.com/photos/294303314/small.jpeg', 20, 60, 12, 30, 800, 20000),
('86f68e06-3024-51fa-a31c-9fd2ed989c6a', 'Mini monstera', 'Rhaphidophora tetrasperma', NULL, 20, 60, 12, 30, 800, 20000),
('b8f32e59-c308-5638-a273-2b22ee09414b', 'Boxwood', 'Buxus sempervirens', 'https://inaturalist-open-data.s3.amazonaws.com/photos/35061056/small.jpeg', 25, 60, 13, 30, 5000, 40000),
('0af39601-6f5d-5436-907c-a811d9070558', 'Clivia', 'Clivia miniata', 'https://inaturalist-open-data.s3.amazonaws.com/photos/2053319/small.jpg', 30, 65, 13, 28, 5000, 40000),
('05f9326f-c0db-5010-a7f8-6c45dbb9d647', 'Dendrobium orchid', 'Dendrobium nobile', 'https://inaturalist-open-data.s3.amazonaws.com/photos/464987580/small.jpg', 30, 65, 13, 28, 5000, 40000)
ON CONFLICT (id) DO NOTHING;
