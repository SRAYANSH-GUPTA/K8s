#!/bin/bash

# Script to run the leaderboard database migration

if [ -z "$POSTGRES_URI" ]; then
    echo "Error: POSTGRES_URI environment variable is not set"
    echo "Usage: export POSTGRES_URI='your_postgres_connection_string'"
    exit 1
fi

echo "Running leaderboard migration..."
psql "$POSTGRES_URI" -f migrations/001_create_game_leaderboard.sql

if [ $? -eq 0 ]; then
    echo "✓ Migration completed successfully!"
else
    echo "✗ Migration failed!"
    exit 1
fi
