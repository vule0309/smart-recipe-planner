-- Unit-aware atomic RPCs for cooking confirmation and undo (F04.3 fix).
-- Converts between lot units and movement/allocation units using the same
-- canonical units and factors as ExactQuantity / MeasurementUnit in Dart.

create or replace function public.srp_unit_canonical(p_unit text)
returns text
language sql
immutable
as $$
  select case p_unit
    when 'g' then 'g'
    when 'kg' then 'g'
    when 'ml' then 'ml'
    when 'l' then 'ml'
    when 'tbsp' then 'ml'
    when 'tsp' then 'ml'
    else p_unit
  end;
$$;

create or replace function public.srp_unit_factor(p_unit text)
returns bigint
language sql
immutable
as $$
  select case p_unit
    when 'kg' then 1000::bigint
    when 'l' then 1000::bigint
    when 'tbsp' then 15::bigint
    when 'tsp' then 5::bigint
    else 1::bigint
  end;
$$;

create or replace function public.rpc_sync_cook_confirm(
  p_operation_id text,
  p_meal_entry_id text,
  p_actual_usages jsonb,
  p_lot_allocations jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_existing record;
  v_meal record;
  v_alloc jsonb;
  v_lot record;
  v_lot_id text;
  v_ing_id text;
  v_deduct bigint;
  v_unit text;
  v_lot_canon bigint;
  v_deduct_canon bigint;
  v_rem_canon bigint;
  v_lot_factor bigint;
  v_next_qty bigint;
  v_next_unit text;
begin
  if v_owner is null then
    raise exception 'unauthorized';
  end if;

  -- 1. Idempotency check by operation_id
  select status, result_code, result_message
    into v_existing
    from public.processed_operations
   where operation_id = p_operation_id
     and owner_id = v_owner;

  if found then
    return jsonb_build_object(
      'status', v_existing.status,
      'result_code', v_existing.result_code,
      'result_message', v_existing.result_message
    );
  end if;

  -- 2. Lock and verify meal_entry
  select id, cooking_status, is_deleted
    into v_meal
    from public.meal_entries
   where id = p_meal_entry_id
     and owner_id = v_owner
   for update;

  if not found or v_meal.is_deleted then
    insert into public.processed_operations (
      operation_id, owner_id, aggregate_type, aggregate_id, operation_type,
      status, result_code, result_message
    ) values (
      p_operation_id, v_owner, 'cooking_event', p_operation_id, 'cook_confirm',
      'rejected', 'meal_entry_not_found', 'Không tìm thấy món trong thực đơn trên máy chủ.'
    );
    return jsonb_build_object(
      'status', 'rejected',
      'result_code', 'meal_entry_not_found',
      'result_message', 'Không tìm thấy món trong thực đơn trên máy chủ.'
    );
  end if;

  if v_meal.cooking_status <> 'planned' then
    insert into public.processed_operations (
      operation_id, owner_id, aggregate_type, aggregate_id, operation_type,
      status, result_code, result_message
    ) values (
      p_operation_id, v_owner, 'cooking_event', p_operation_id, 'cook_confirm',
      'rejected', 'already_cooked', 'Món ăn này đã được ghi nhận nấu trước đó.'
    );
    return jsonb_build_object(
      'status', 'rejected',
      'result_code', 'already_cooked',
      'result_message', 'Món ăn này đã được ghi nhận nấu trước đó.'
    );
  end if;

  -- 3. Lock and validate all allocated pantry lots (unit-aware) before mutating any row
  for v_alloc in select * from jsonb_array_elements(coalesce(p_lot_allocations, '[]'::jsonb))
  loop
    v_lot_id := v_alloc->>'pantryLotId';
    v_deduct := (v_alloc->>'deductedMillis')::bigint;
    v_unit := v_alloc->>'unit';

    select id, quantity_millis, unit, is_deleted
      into v_lot
      from public.pantry_lots
     where id = v_lot_id
       and owner_id = v_owner
     for update;

    if not found or v_lot.is_deleted then
      insert into public.processed_operations (
        operation_id, owner_id, aggregate_type, aggregate_id, operation_type,
        status, result_code, result_message
      ) values (
        p_operation_id, v_owner, 'cooking_event', p_operation_id, 'cook_confirm',
        'rejected', 'insufficient_stock',
        'Tồn kho trên máy chủ không đủ để trừ theo ghi nhận.'
      );
      return jsonb_build_object(
        'status', 'rejected',
        'result_code', 'insufficient_stock',
        'result_message', 'Tồn kho trên máy chủ không đủ để trừ theo ghi nhận.'
      );
    end if;

    if public.srp_unit_canonical(v_lot.unit) <> public.srp_unit_canonical(v_unit) then
      insert into public.processed_operations (
        operation_id, owner_id, aggregate_type, aggregate_id, operation_type,
        status, result_code, result_message
      ) values (
        p_operation_id, v_owner, 'cooking_event', p_operation_id, 'cook_confirm',
        'rejected', 'incompatible_units',
        'Đơn vị lô trên máy chủ không tương thích với lượng trừ.'
      );
      return jsonb_build_object(
        'status', 'rejected',
        'result_code', 'incompatible_units',
        'result_message', 'Đơn vị lô trên máy chủ không tương thích với lượng trừ.'
      );
    end if;

    v_lot_canon := v_lot.quantity_millis * public.srp_unit_factor(v_lot.unit);
    v_deduct_canon := v_deduct * public.srp_unit_factor(v_unit);

    if v_lot_canon < v_deduct_canon then
      insert into public.processed_operations (
        operation_id, owner_id, aggregate_type, aggregate_id, operation_type,
        status, result_code, result_message
      ) values (
        p_operation_id, v_owner, 'cooking_event', p_operation_id, 'cook_confirm',
        'rejected', 'insufficient_stock',
        'Tồn kho trên máy chủ không đủ để trừ theo ghi nhận.'
      );
      return jsonb_build_object(
        'status', 'rejected',
        'result_code', 'insufficient_stock',
        'result_message', 'Tồn kho trên máy chủ không đủ để trừ theo ghi nhận.'
      );
    end if;
  end loop;

  -- 4. Apply unit-aware deductions, cooking_event, stock_movements, and meal_entry update atomically
  insert into public.cooking_events (
    id, owner_id, meal_entry_id, status, actual_usages_json
  ) values (
    p_operation_id, v_owner, p_meal_entry_id, 'confirmed', coalesce(p_actual_usages, '[]'::jsonb)
  );

  for v_alloc in select * from jsonb_array_elements(coalesce(p_lot_allocations, '[]'::jsonb))
  loop
    v_lot_id := v_alloc->>'pantryLotId';
    v_ing_id := v_alloc->>'ingredientId';
    v_deduct := (v_alloc->>'deductedMillis')::bigint;
    v_unit := v_alloc->>'unit';

    select id, quantity_millis, unit
      into v_lot
      from public.pantry_lots
     where id = v_lot_id
       and owner_id = v_owner;

    v_lot_factor := public.srp_unit_factor(v_lot.unit);
    v_lot_canon := v_lot.quantity_millis * v_lot_factor;
    v_deduct_canon := v_deduct * public.srp_unit_factor(v_unit);
    v_rem_canon := v_lot_canon - v_deduct_canon;

    if v_rem_canon % v_lot_factor = 0 then
      v_next_qty := v_rem_canon / v_lot_factor;
      v_next_unit := v_lot.unit;
    else
      v_next_qty := v_rem_canon;
      v_next_unit := public.srp_unit_canonical(v_lot.unit);
    end if;

    update public.pantry_lots
       set quantity_millis = v_next_qty,
           unit = v_next_unit,
           has_history = true
     where id = v_lot_id
       and owner_id = v_owner;

    insert into public.stock_movements (
      id, owner_id, cooking_event_id, pantry_lot_id, ingredient_id, delta_millis, unit
    ) values (
      gen_random_uuid()::text, v_owner, p_operation_id, v_lot_id, v_ing_id, -v_deduct, v_unit
    );
  end loop;

  update public.meal_entries
     set cooking_status = 'cooked'
   where id = p_meal_entry_id
     and owner_id = v_owner;

  insert into public.processed_operations (
    operation_id, owner_id, aggregate_type, aggregate_id, operation_type, status
  ) values (
    p_operation_id, v_owner, 'cooking_event', p_operation_id, 'cook_confirm', 'accepted'
  );

  return jsonb_build_object('status', 'accepted');
end;
$$;

create or replace function public.rpc_sync_cook_undo(
  p_operation_id text,
  p_cooking_event_id text,
  p_meal_entry_id text
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_owner uuid := auth.uid();
  v_existing record;
  v_event record;
  v_mov record;
  v_lot record;
  v_lot_factor bigint;
  v_lot_canon bigint;
  v_restore_canon bigint;
  v_total_canon bigint;
  v_next_qty bigint;
  v_next_unit text;
begin
  if v_owner is null then
    raise exception 'unauthorized';
  end if;

  select status, result_code, result_message
    into v_existing
    from public.processed_operations
   where operation_id = p_operation_id
     and owner_id = v_owner;

  if found then
    return jsonb_build_object(
      'status', v_existing.status,
      'result_code', v_existing.result_code,
      'result_message', v_existing.result_message
    );
  end if;

  select id, status
    into v_event
    from public.cooking_events
   where id = p_cooking_event_id
     and owner_id = v_owner
   for update;

  if not found or v_event.status <> 'confirmed' then
    insert into public.processed_operations (
      operation_id, owner_id, aggregate_type, aggregate_id, operation_type,
      status, result_code, result_message
    ) values (
      p_operation_id, v_owner, 'cooking_event', p_cooking_event_id, 'cook_undo',
      'rejected', 'not_confirmed', 'Không tìm thấy lần nấu hợp lệ để hoàn tác.'
    );
    return jsonb_build_object(
      'status', 'rejected',
      'result_code', 'not_confirmed',
      'result_message', 'Không tìm thấy lần nấu hợp lệ để hoàn tác.'
    );
  end if;

  for v_mov in
    select id, pantry_lot_id, ingredient_id, delta_millis, unit
      from public.stock_movements
     where cooking_event_id = p_cooking_event_id
       and owner_id = v_owner
       and delta_millis < 0
  loop
    select id, quantity_millis, unit
      into v_lot
      from public.pantry_lots
     where id = v_mov.pantry_lot_id
       and owner_id = v_owner
     for update;

    v_lot_factor := public.srp_unit_factor(v_lot.unit);
    v_lot_canon := v_lot.quantity_millis * v_lot_factor;
    v_restore_canon := (-v_mov.delta_millis) * public.srp_unit_factor(v_mov.unit);
    v_total_canon := v_lot_canon + v_restore_canon;

    if v_total_canon % v_lot_factor = 0 then
      v_next_qty := v_total_canon / v_lot_factor;
      v_next_unit := v_lot.unit;
    else
      v_next_qty := v_total_canon;
      v_next_unit := public.srp_unit_canonical(v_lot.unit);
    end if;

    update public.pantry_lots
       set quantity_millis = v_next_qty,
           unit = v_next_unit,
           is_deleted = false
     where id = v_mov.pantry_lot_id
       and owner_id = v_owner;

    insert into public.stock_movements (
      id, owner_id, cooking_event_id, pantry_lot_id, ingredient_id,
      delta_millis, unit, reversed_movement_id
    ) values (
      gen_random_uuid()::text, v_owner, p_cooking_event_id,
      v_mov.pantry_lot_id, v_mov.ingredient_id,
      -v_mov.delta_millis, v_mov.unit, v_mov.id
    );
  end loop;

  update public.cooking_events
     set status = 'undone'
   where id = p_cooking_event_id
     and owner_id = v_owner;

  update public.meal_entries
     set cooking_status = 'planned'
   where id = p_meal_entry_id
     and owner_id = v_owner;

  insert into public.processed_operations (
    operation_id, owner_id, aggregate_type, aggregate_id, operation_type, status
  ) values (
    p_operation_id, v_owner, 'cooking_event', p_cooking_event_id, 'cook_undo', 'accepted'
  );

  return jsonb_build_object('status', 'accepted');
end;
$$;

grant execute on function public.srp_unit_canonical(text) to authenticated;
grant execute on function public.srp_unit_factor(text) to authenticated;
grant execute on function public.rpc_sync_cook_confirm(text, text, jsonb, jsonb) to authenticated;
grant execute on function public.rpc_sync_cook_undo(text, text, text) to authenticated;
