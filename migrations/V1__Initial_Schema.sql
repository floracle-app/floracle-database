-- Extensions pg_partman and pg_cron must be enabled via the Supabase UI before running this script.

-- 0. Zip Code Reference Lookup (For Open-Meteo Geocoding)
CREATE TABLE zip_code (
    zip_code VARCHAR(10) PRIMARY KEY,
    latitude DECIMAL NOT NULL,
    longitude DECIMAL NOT NULL
);
CREATE INDEX idx_zip_code_coords ON zip_code (latitude, longitude);

-- 1. Climates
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

-- 2. Users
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

-- 3. Zones
CREATE TABLE zone (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    name VARCHAR(255) NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_zone_user FOREIGN KEY (user_id) REFERENCES "user"(id) ON DELETE CASCADE
);

-- 4. Zone Sensors
CREATE TABLE zone_sensor (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    zone_id UUID NOT NULL,
    model VARCHAR(255),
    paired_at TIMESTAMP,
    CONSTRAINT fk_zone_sensor_zone FOREIGN KEY (zone_id) REFERENCES zone(id) ON DELETE CASCADE
);

-- 5. Vessels
CREATE TABLE vessel (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    zone_id UUID NOT NULL,
    vessel_label VARCHAR(255),
    soil_type VARCHAR(255),
    vessel_size INT,
    photo_url VARCHAR(500),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_vessel_zone FOREIGN KEY (zone_id) REFERENCES zone(id) ON DELETE CASCADE
);

-- 6. Plants
CREATE TABLE plant (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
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
    CONSTRAINT fk_plant_vessel FOREIGN KEY (vessel_id) REFERENCES vessel(id) ON DELETE CASCADE
);

-- 7. Vessel Sensors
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

-- 8. Care Action Types
CREATE TABLE care_action_type (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255),
    description VARCHAR(500)
);

-- 9. Care Logs
CREATE TABLE care_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plant_id UUID NOT NULL,
    action_type_id UUID NOT NULL,
    note VARCHAR(500),
    logged_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_care_log_plant FOREIGN KEY (plant_id) REFERENCES plant(id) ON DELETE CASCADE,
    CONSTRAINT fk_care_log_action FOREIGN KEY (action_type_id) REFERENCES care_action_type(id) ON DELETE RESTRICT
);

-- 10. Alert Types
CREATE TABLE alert_type (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255),
    severity VARCHAR(100),
    description VARCHAR(500)
);

-- 11. Alerts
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

-- 12. Prediction Types
CREATE TABLE prediction_type (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255)
);

-- 13. Watering Predictions
CREATE TABLE watering_prediction (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
    prediction_type_id UUID,
    predicted_date DATE,
    predicted_at TIMESTAMP,
    confidence DECIMAL,
    CONSTRAINT fk_watering_prediction_vessel FOREIGN KEY (vessel_id) REFERENCES vessel(id) ON DELETE CASCADE,
    CONSTRAINT fk_watering_prediction_type FOREIGN KEY (prediction_type_id) REFERENCES prediction_type(id) ON DELETE SET NULL
);

-- 14. Zone Readings (Partitioned)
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

-- 15. Vessel Readings (Partitioned)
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

-- 16. Climate Readings (Partitioned)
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

-- CRITICAL: pg_partman maintenance
SELECT cron.schedule('pg_partman_maintenance', '@hourly', $$ CALL extensions.run_maintenance_proc(); $$);

-- Performance Indexes
CREATE INDEX idx_zone_reading_zone_time ON zone_reading (zone_id, recorded_at DESC);
CREATE INDEX idx_vessel_reading_vessel_time ON vessel_reading (vessel_id, recorded_at DESC);
CREATE INDEX idx_climate_reading_climate_time ON climate_reading (climate_id, recorded_at DESC);

-- Foreign Key Indexes
CREATE INDEX idx_user_climate_id ON "user" (climate_id);
CREATE INDEX idx_zone_user_id ON zone (user_id);
CREATE INDEX idx_zone_sensor_zone_id ON zone_sensor (zone_id);
CREATE INDEX idx_vessel_zone_id ON vessel (zone_id);
CREATE INDEX idx_plant_vessel_id ON plant (vessel_id);
CREATE INDEX idx_vessel_sensor_vessel_id ON vessel_sensor (vessel_id);
CREATE INDEX idx_watering_prediction_vessel_id ON watering_prediction (vessel_id);
CREATE INDEX idx_care_log_plant_id ON care_log (plant_id);
CREATE INDEX idx_alert_plant_id ON alert (plant_id);

-- Automated Data Retention Cleanup
SELECT cron.schedule('cleanup_care_log', '0 0 * * *', $$
    DELETE FROM care_log WHERE logged_at < NOW() - INTERVAL '1 month';
$$);

SELECT cron.schedule('cleanup_zone_reading_retention', '0 0 * * *', $$
    DELETE FROM zone_reading zr
    USING zone z, "user" u
    WHERE zr.zone_id = z.id AND z.user_id = u.id 
    AND zr.recorded_at < NOW() - (COALESCE(u.data_retention_days, 180) * INTERVAL '1 day');
$$);

SELECT cron.schedule('cleanup_vessel_reading_retention', '0 0 * * *', $$
    DELETE FROM vessel_reading vr
    USING vessel v, zone z, "user" u
    WHERE vr.vessel_id = v.id AND v.zone_id = z.id AND z.user_id = u.id 
    AND vr.recorded_at < NOW() - (COALESCE(u.data_retention_days, 180) * INTERVAL '1 day');
$$);

SELECT cron.schedule('cleanup_climate_reading_6mo', '0 0 * * *', $$
    DELETE FROM climate_reading WHERE recorded_at < NOW() - INTERVAL '6 months';
$$);
