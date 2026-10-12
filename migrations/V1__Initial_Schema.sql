-- Extensions pg_partman and pg_cron must be enabled via the Supabase UI before running this script.

-- 0. Zip Codes Reference Lookup (For Open-Meteo Geocoding)
CREATE TABLE zip_codes (
    zip_code VARCHAR(10) PRIMARY KEY,
    city VARCHAR(100),
    state_code VARCHAR(10),
    latitude DECIMAL(9, 6) NOT NULL,
    longitude DECIMAL(9, 6) NOT NULL
);
CREATE INDEX idx_zip_codes_coords ON zip_codes (latitude, longitude);

-- 1. Climates
CREATE TABLE climates (
    region_id VARCHAR(30) PRIMARY KEY,
    latitude DECIMAL NOT NULL,
    longitude DECIMAL NOT NULL,
    winter_solar_avg DECIMAL,
    summer_solar_avg DECIMAL,
    min_temp_c DECIMAL,
    max_temp_c DECIMAL,
    last_updated TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- 2. Users (Included Discord updates & Data retention default)
CREATE TABLE users (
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
    CONSTRAINT fk_users_climate FOREIGN KEY (climate_id) REFERENCES climates(region_id) ON DELETE SET NULL
);

-- 3. Zones
CREATE TABLE zones (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL,
    name VARCHAR(255) NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_zones_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

-- 4. Zone Sensors
CREATE TABLE zone_sensors (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    zone_id UUID NOT NULL,
    model VARCHAR(255),
    paired_at TIMESTAMP,
    CONSTRAINT fk_zone_sensors_zone FOREIGN KEY (zone_id) REFERENCES zones(id) ON DELETE CASCADE
);

-- 5. Vessels
CREATE TABLE vessels (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    zone_id UUID NOT NULL,
    vessel_label VARCHAR(255),
    soil_type VARCHAR(255),
    vessel_size INT,
    photo_url VARCHAR(500),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_vessels_zone FOREIGN KEY (zone_id) REFERENCES zones(id) ON DELETE CASCADE
);

-- 6. Plants
CREATE TABLE plants (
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
    CONSTRAINT fk_plants_vessel FOREIGN KEY (vessel_id) REFERENCES vessels(id) ON DELETE CASCADE
);

-- 7. Vessel Sensors
CREATE TABLE vessel_sensors (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
    model VARCHAR(255),
    dry_val INT,
    wet_val INT,
    paired_at TIMESTAMP,
    last_calibrated TIMESTAMP,
    CONSTRAINT fk_vessel_sensors_vessel FOREIGN KEY (vessel_id) REFERENCES vessels(id) ON DELETE CASCADE
);

-- 8. Care Action Types
CREATE TABLE care_action_types (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255),
    description VARCHAR(500)
);

-- 9. Care Logs
CREATE TABLE care_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plant_id UUID NOT NULL,
    action_type_id UUID NOT NULL,
    note VARCHAR(500),
    logged_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_care_logs_plant FOREIGN KEY (plant_id) REFERENCES plants(id) ON DELETE CASCADE,
    CONSTRAINT fk_care_logs_action FOREIGN KEY (action_type_id) REFERENCES care_action_types(id) ON DELETE RESTRICT
);

-- 10. Alert Types
CREATE TABLE alert_types (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255),
    severity VARCHAR(100),
    description VARCHAR(500)
);

-- 11. Alerts
CREATE TABLE alerts (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    plant_id UUID NOT NULL,
    alert_type_id UUID NOT NULL,
    message VARCHAR(500),
    due_at TIMESTAMP,
    resolved BOOLEAN DEFAULT FALSE,
    CONSTRAINT fk_alerts_plant FOREIGN KEY (plant_id) REFERENCES plants(id) ON DELETE CASCADE,
    CONSTRAINT fk_alerts_type FOREIGN KEY (alert_type_id) REFERENCES alert_types(id) ON DELETE RESTRICT
);

-- 12. Prediction Types
CREATE TABLE prediction_types (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255)
);

-- 13. Watering Predictions
CREATE TABLE watering_predictions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
    prediction_type_id UUID,
    predicted_date DATE,
    predicted_at TIMESTAMP,
    confidence DECIMAL,
    CONSTRAINT fk_predictions_vessel FOREIGN KEY (vessel_id) REFERENCES vessels(id) ON DELETE CASCADE,
    CONSTRAINT fk_predictions_type FOREIGN KEY (prediction_type_id) REFERENCES prediction_types(id) ON DELETE SET NULL
);

-- 14. Zone Readings (Partitioned)
CREATE TABLE zone_readings (
    id UUID DEFAULT gen_random_uuid(),
    zone_id UUID NOT NULL,
    light INT,
    air_temp DECIMAL,
    air_humidity DECIMAL,
    recorded_at TIMESTAMP NOT NULL,
    PRIMARY KEY (id, recorded_at),
    CONSTRAINT fk_zone_readings_zone FOREIGN KEY (zone_id) REFERENCES zones(id) ON DELETE CASCADE
) PARTITION BY RANGE (recorded_at);

SELECT extensions.create_parent(
    p_parent_table => 'public.zone_readings',
    p_control => 'recorded_at',
    p_interval => '1 month',
    p_premake => 4
);

-- 15. Vessel Readings (Partitioned)
CREATE TABLE vessel_readings (
    id UUID DEFAULT gen_random_uuid(),
    vessel_id UUID NOT NULL,
    soil_moisture INT,
    soil_temp DECIMAL,
    reading_type VARCHAR(50),
    recorded_at TIMESTAMP NOT NULL,
    PRIMARY KEY (id, recorded_at),
    CONSTRAINT fk_vessel_readings_vessel FOREIGN KEY (vessel_id) REFERENCES vessels(id) ON DELETE CASCADE
) PARTITION BY RANGE (recorded_at);

SELECT extensions.create_parent(
    p_parent_table => 'public.vessel_readings',
    p_control => 'recorded_at',
    p_interval => '1 month',
    p_premake => 4
);

-- 16. Climate Readings (Partitioned, New from Discord)
CREATE TABLE climate_readings (
    id UUID DEFAULT gen_random_uuid(),
    climate_id VARCHAR(30) NOT NULL,
    temp DECIMAL,
    humidity DECIMAL,
    recorded_at TIMESTAMP NOT NULL,
    PRIMARY KEY (id, recorded_at),
    CONSTRAINT fk_climate_readings_climate FOREIGN KEY (climate_id) REFERENCES climates(region_id) ON DELETE CASCADE
) PARTITION BY RANGE (recorded_at);

SELECT extensions.create_parent(
    p_parent_table => 'public.climate_readings',
    p_control => 'recorded_at',
    p_interval => '1 month',
    p_premake => 4
);

-- CRITICAL: pg_partman maintenance
SELECT cron.schedule('pg_partman_maintenance', '@hourly', $$ CALL extensions.run_maintenance_proc(); $$);

-- Create indexes for performance optimization
CREATE INDEX idx_zone_readings_zone_time ON zone_readings (zone_id, recorded_at DESC);
CREATE INDEX idx_vessel_readings_vessel_time ON vessel_readings (vessel_id, recorded_at DESC);
CREATE INDEX idx_climate_readings_climate_time ON climate_readings (climate_id, recorded_at DESC);

-- Foreign Key Indexes to prevent sequential scans on relations
CREATE INDEX idx_users_climate_id ON users (climate_id);
CREATE INDEX idx_zones_user_id ON zones (user_id);
CREATE INDEX idx_zone_sensors_zone_id ON zone_sensors (zone_id);
CREATE INDEX idx_vessels_zone_id ON vessels (zone_id);
CREATE INDEX idx_plants_vessel_id ON plants (vessel_id);
CREATE INDEX idx_vessel_sensors_vessel_id ON vessel_sensors (vessel_id);
CREATE INDEX idx_watering_predictions_vessel_id ON watering_predictions (vessel_id);
CREATE INDEX idx_care_logs_plant_id ON care_logs (plant_id);
CREATE INDEX idx_alerts_plant_id ON alerts (plant_id);

-- 1. Delete Care Logs older than 1 month
SELECT cron.schedule('cleanup_care_logs', '0 0 * * *', $$
    DELETE FROM care_logs WHERE logged_at < NOW() - INTERVAL '1 month';
$$);

-- 2. Delete Sensor Readings older than each user's data retention setting (default 180 days)
SELECT cron.schedule('cleanup_zone_readings_retention', '0 0 * * *', $$
    DELETE FROM zone_readings zr
    USING zones z, users u
    WHERE zr.zone_id = z.id AND z.user_id = u.id 
    AND zr.recorded_at < NOW() - (COALESCE(u.data_retention_days, 180) * INTERVAL '1 day');
$$);

SELECT cron.schedule('cleanup_vessel_readings_retention', '0 0 * * *', $$
    DELETE FROM vessel_readings vr
    USING vessels v, zones z, users u
    WHERE vr.vessel_id = v.id AND v.zone_id = z.id AND z.user_id = u.id 
    AND vr.recorded_at < NOW() - (COALESCE(u.data_retention_days, 180) * INTERVAL '1 day');
$$);

-- 3. Delete Climate Readings older than 6 months (weather cache retention)
SELECT cron.schedule('cleanup_climate_readings_6mo', '0 0 * * *', $$
    DELETE FROM climate_readings WHERE recorded_at < NOW() - INTERVAL '6 months';
$$);
