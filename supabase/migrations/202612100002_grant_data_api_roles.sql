-- Explicit Data API grants for authenticated users when auto-grant is disabled.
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
