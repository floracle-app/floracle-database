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
DROP TABLE IF EXISTS public.alert CASCADE;
DROP TABLE IF EXISTS public.alert_type CASCADE;
DROP TABLE IF EXISTS public.care_log CASCADE;
DROP TABLE IF EXISTS public.care_action_type CASCADE;
DROP TABLE IF EXISTS public.watering_prediction CASCADE;
DROP TABLE IF EXISTS public.prediction_type CASCADE;
DROP TABLE IF EXISTS public.plant CASCADE;
DROP TABLE IF EXISTS public.vessel_sensor CASCADE;
DROP TABLE IF EXISTS public.zone_sensor CASCADE;
DROP TABLE IF EXISTS public.vessel CASCADE;
DROP TABLE IF EXISTS public.zone CASCADE;
DROP TABLE IF EXISTS public."user" CASCADE;
DROP TABLE IF EXISTS public.climate CASCADE;
DROP TABLE IF EXISTS public.zone_data CASCADE;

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

-- Alerts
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

-- Alert Types Seed Data
INSERT INTO alert_type (id, name, severity, description) VALUES
    ('77777777-7777-7777-7777-777777777777', 'LOW_MOISTURE', 'WARNING', 'Soil moisture has fallen below minimum safe threshold'),
    ('88888888-8888-8888-8888-888888888888', 'HIGH_TEMP', 'CRITICAL', 'Ambient or soil temperature exceeds survival limit'),
    ('99999999-9999-9999-9999-999999999999', 'LOW_LIGHT', 'INFO', 'Light exposure is inadequate for healthy growth')
ON CONFLICT (id) DO NOTHING;
