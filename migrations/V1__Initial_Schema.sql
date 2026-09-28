-- Extensions pg_partman and pg_cron must be enabled via the Supabase UI before running this script.

-- User Table
CREATE TABLE "user" (
    id BIGSERIAL PRIMARY KEY,
    email VARCHAR(255) UNIQUE NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    location VARCHAR(255),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP NOT NULL
);

-- Sensor Table
CREATE TABLE sensor (
    id BIGSERIAL PRIMARY KEY,
    calibration_low INT,
    calibration_high INT,
    paired_at TIMESTAMP,
    last_seen_at TIMESTAMP
);

-- Plant Table
CREATE TABLE plant (
    id BIGSERIAL PRIMARY KEY,
    user_id BIGINT NOT NULL,
    sensor_id BIGINT, -- Nullable as a plant might not have a sensor yet
    name VARCHAR(255) NOT NULL,
    photo_url VARCHAR(500),
    species_id VARCHAR(100),
    ideal_moisture_low DOUBLE PRECISION,
    ideal_moisture_high DOUBLE PRECISION,
    ideal_temp_low DOUBLE PRECISION,
    ideal_temp_high DOUBLE PRECISION,
    CONSTRAINT fk_user FOREIGN KEY (user_id) REFERENCES "user"(id) ON DELETE CASCADE,
    CONSTRAINT fk_sensor FOREIGN KEY (sensor_id) REFERENCES sensor(id) ON DELETE SET NULL
);

-- Sensor Reading Table (Native Partitioning for pg_partman)
CREATE TABLE sensor_reading (
    id BIGSERIAL,
    sensor_id BIGINT NOT NULL,
    "timestamp" TIMESTAMP NOT NULL,
    soil_humidity_raw INT,
    soil_humidity_clean DOUBLE PRECISION,
    soil_conductivity_raw INT,
    soil_conductivity_clean DOUBLE PRECISION,
    light_raw INT,
    light_clean DOUBLE PRECISION,
    env_humidity_raw INT,
    env_humidity_clean DOUBLE PRECISION,
    env_temp_raw INT,
    env_temp_clean DOUBLE PRECISION,
    -- For partitioning, the partition key must be part of the primary key
    PRIMARY KEY (id, "timestamp"),
    CONSTRAINT fk_reading_sensor FOREIGN KEY (sensor_id) REFERENCES sensor(id) ON DELETE CASCADE
) PARTITION BY RANGE ("timestamp");

-- Convert sensor_reading to use pg_partman to auto-generate 7-day chunks
SELECT extensions.create_parent(
    p_parent_table => 'public.sensor_reading',
    p_control => 'timestamp',
    p_interval => '7 days',
    p_premake => 4
);

-- CRITICAL: pg_partman requires a cron job to continually generate future partitions.
-- Without this, your database will CRASH with a "no partition found" error after 4 weeks.
SELECT cron.schedule('pg_partman_maintenance', '@hourly', $$
    CALL extensions.run_maintenance_proc();
$$);

-- Create indexes for performance optimization on frequent dashboard queries
CREATE INDEX idx_sensor_reading_sensor_time ON sensor_reading (sensor_id, "timestamp" DESC);
CREATE INDEX idx_plant_user_id ON plant (user_id);
