<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('oauth_clients', 'owner_type')) {
            // New clients store explicit URIs and grants; NULL keeps Passport's fallback for legacy rows.
            foreach (['redirect_uris', 'grant_types'] as $column) {
                if (! Schema::hasColumn('oauth_clients', $column)) {
                    Schema::table('oauth_clients', fn (Blueprint $table) => $table->json($column)->nullable());
                }
            }

            return;
        }

        foreach ([
            'redirect' => fn (Blueprint $table) => $table->text('redirect')->nullable(),
            'user_id' => fn (Blueprint $table) => $table->unsignedBigInteger('user_id')->nullable()->index(),
            'personal_access_client' => fn (Blueprint $table) => $table->boolean('personal_access_client')->default(false),
            'password_client' => fn (Blueprint $table) => $table->boolean('password_client')->default(false),
        ] as $column => $addColumn) {
            if (! Schema::hasColumn('oauth_clients', $column)) {
                Schema::table('oauth_clients', $addColumn);
            }
        }

        // Keep Passport's original JSON and owner fields, client IDs, and token references.
        DB::table('oauth_clients')->whereNull('redirect')->chunkById(500, function ($clients) {
            foreach ($clients as $client) {
                $grants = json_decode($client->grant_types, true, flags: JSON_THROW_ON_ERROR);
                DB::table('oauth_clients')->where('id', $client->id)->update([
                    'redirect' => implode(',', json_decode($client->redirect_uris, true, flags: JSON_THROW_ON_ERROR)),
                    'user_id' => $client->owner_type === \App\Models\User::class ? $client->owner_id : null,
                    'personal_access_client' => $grants === ['personal_access'],
                    'password_client' => in_array('password', $grants, true),
                ]);
            }
        });
    }

    public function down(): void
    {
        // Leave the compatibility columns in place; 8.8.7 still uses the original fields.
    }
};
