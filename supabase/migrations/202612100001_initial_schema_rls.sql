-- Initial Supabase PostgreSQL schema and Row-Level Security (RLS) policies
-- for Sổ Tay Món Ăn (F04.1).

create extension if not exists "pgcrypto";

-- 1. Canonical Ingredients
create table if not exists public.ingredients (
  id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  normalized_name text not null,
  unit_group text not null,
  default_unit text not null,
  is_starter_catalog boolean not null default false,
  version integer not null default 1,
  is_deleted boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_ingredients_owner on public.ingredients(owner_id);

-- 2. Pantry Lots
create table if not exists public.pantry_lots (
  id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  ingredient_id text not null references public.ingredients(id),
  quantity_millis bigint not null check (quantity_millis >= 0),
  unit text not null,
  expiry_date_iso text null,
  has_history boolean not null default false,
  version integer not null default 1,
  is_deleted boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_pantry_lots_owner on public.pantry_lots(owner_id);

-- 3. Recipes
create table if not exists public.recipes (
  id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  name text not null,
  base_servings integer not null check (base_servings > 0),
  estimated_minutes integer null check (estimated_minutes is null or estimated_minutes > 0),
  is_favorite boolean not null default false,
  source text not null,
  version integer not null default 1,
  is_deleted boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_recipes_owner on public.recipes(owner_id);

-- 4. Recipe Ingredients (child of recipes)
create table if not exists public.recipe_ingredients (
  id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  recipe_id text not null references public.recipes(id) on delete cascade,
  ingredient_id text null references public.ingredients(id),
  display_name text not null,
  quantity_millis bigint null,
  unit text null,
  is_optional boolean not null default false,
  note text null,
  sort_order integer not null default 0
);

create index if not exists idx_recipe_ingredients_recipe on public.recipe_ingredients(recipe_id);

-- 5. Recipe Steps (child of recipes)
create table if not exists public.recipe_steps (
  id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  recipe_id text not null references public.recipes(id) on delete cascade,
  step_number integer not null check (step_number > 0),
  instruction text not null
);

create index if not exists idx_recipe_steps_recipe on public.recipe_steps(recipe_id);

-- 6. Meal Entries
create table if not exists public.meal_entries (
  id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  meal_date_iso text not null,
  meal_slot text not null,
  planned_servings integer not null check (planned_servings > 0),
  source_recipe_id text null,
  snapshot_json jsonb not null,
  cooking_status text not null,
  version integer not null default 1,
  is_deleted boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_meal_entries_owner_date on public.meal_entries(owner_id, meal_date_iso);

-- 7. Cooking Events
create table if not exists public.cooking_events (
  id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  meal_entry_id text not null references public.meal_entries(id),
  status text not null,
  actual_usages_json jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_cooking_events_owner on public.cooking_events(owner_id);

-- 8. Stock Movements (child of cooking_events + pantry_lots)
create table if not exists public.stock_movements (
  id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  cooking_event_id text not null references public.cooking_events(id),
  pantry_lot_id text not null references public.pantry_lots(id),
  ingredient_id text not null,
  delta_millis bigint not null,
  unit text not null,
  reversed_movement_id text null,
  created_at timestamptz not null default now()
);

create index if not exists idx_stock_movements_owner on public.stock_movements(owner_id);

-- 9. Idempotent Sync Operation Log
create table if not exists public.processed_operations (
  operation_id text primary key,
  owner_id uuid not null references auth.users(id) on delete cascade,
  aggregate_type text not null,
  aggregate_id text not null,
  operation_type text not null,
  status text not null,
  result_code text null,
  result_message text null,
  created_at timestamptz not null default now()
);

create index if not exists idx_processed_operations_owner on public.processed_operations(owner_id);

-- ============================================================================
-- Row-Level Security (RLS)
-- ============================================================================

alter table public.ingredients enable row level security;
alter table public.pantry_lots enable row level security;
alter table public.recipes enable row level security;
alter table public.recipe_ingredients enable row level security;
alter table public.recipe_steps enable row level security;
alter table public.meal_entries enable row level security;
alter table public.cooking_events enable row level security;
alter table public.stock_movements enable row level security;
alter table public.processed_operations enable row level security;

-- Owner-only policies for root tables
create policy "ingredients_owner_all" on public.ingredients
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create policy "pantry_lots_owner_all" on public.pantry_lots
  for all
  using (owner_id = auth.uid())
  with check (
    owner_id = auth.uid()
    and exists (
      select 1 from public.ingredients i
      where i.id = ingredient_id and i.owner_id = auth.uid()
    )
  );

create policy "recipes_owner_all" on public.recipes
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

-- Child tables enforce BOTH child owner_id AND parent owner_id
create policy "recipe_ingredients_owner_all" on public.recipe_ingredients
  for all
  using (
    owner_id = auth.uid()
    and exists (
      select 1 from public.recipes r
      where r.id = recipe_id and r.owner_id = auth.uid()
    )
  )
  with check (
    owner_id = auth.uid()
    and exists (
      select 1 from public.recipes r
      where r.id = recipe_id and r.owner_id = auth.uid()
    )
  );

create policy "recipe_steps_owner_all" on public.recipe_steps
  for all
  using (
    owner_id = auth.uid()
    and exists (
      select 1 from public.recipes r
      where r.id = recipe_id and r.owner_id = auth.uid()
    )
  )
  with check (
    owner_id = auth.uid()
    and exists (
      select 1 from public.recipes r
      where r.id = recipe_id and r.owner_id = auth.uid()
    )
  );

create policy "meal_entries_owner_all" on public.meal_entries
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

create policy "cooking_events_owner_all" on public.cooking_events
  for all
  using (
    owner_id = auth.uid()
    and exists (
      select 1 from public.meal_entries m
      where m.id = meal_entry_id and m.owner_id = auth.uid()
    )
  )
  with check (
    owner_id = auth.uid()
    and exists (
      select 1 from public.meal_entries m
      where m.id = meal_entry_id and m.owner_id = auth.uid()
    )
  );

create policy "stock_movements_owner_all" on public.stock_movements
  for all
  using (
    owner_id = auth.uid()
    and exists (
      select 1 from public.cooking_events c
      where c.id = cooking_event_id and c.owner_id = auth.uid()
    )
  )
  with check (
    owner_id = auth.uid()
    and exists (
      select 1 from public.cooking_events c
      where c.id = cooking_event_id and c.owner_id = auth.uid()
    )
    and exists (
      select 1 from public.pantry_lots p
      where p.id = pantry_lot_id and p.owner_id = auth.uid()
    )
  );

create policy "processed_operations_owner_all" on public.processed_operations
  for all using (owner_id = auth.uid()) with check (owner_id = auth.uid());

-- Explicit Data API grants (required when auto-grant is disabled)
grant usage on schema public to authenticated;
grant select, insert, update, delete on table
  public.ingredients,
  public.pantry_lots,
  public.recipes,
  public.recipe_ingredients,
  public.recipe_steps,
  public.meal_entries,
  public.cooking_events,
  public.stock_movements,
  public.processed_operations
to authenticated;
