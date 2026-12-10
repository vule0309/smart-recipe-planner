-- Ensure server-managed updated_at timestamps advance on every update
-- for reliable monotonic cursor-based sync pulls (F04.2).

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists trg_ingredients_updated_at on public.ingredients;
create trigger trg_ingredients_updated_at
  before update on public.ingredients
  for each row execute function public.set_updated_at();

drop trigger if exists trg_pantry_lots_updated_at on public.pantry_lots;
create trigger trg_pantry_lots_updated_at
  before update on public.pantry_lots
  for each row execute function public.set_updated_at();

drop trigger if exists trg_recipes_updated_at on public.recipes;
create trigger trg_recipes_updated_at
  before update on public.recipes
  for each row execute function public.set_updated_at();

drop trigger if exists trg_meal_entries_updated_at on public.meal_entries;
create trigger trg_meal_entries_updated_at
  before update on public.meal_entries
  for each row execute function public.set_updated_at();

drop trigger if exists trg_cooking_events_updated_at on public.cooking_events;
create trigger trg_cooking_events_updated_at
  before update on public.cooking_events
  for each row execute function public.set_updated_at();
