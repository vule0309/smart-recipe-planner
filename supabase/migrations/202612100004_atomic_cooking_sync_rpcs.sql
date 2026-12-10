-- Atomic and idempotent RPCs for syncing cooking confirmations and undos (F04.3).
-- Uses auth.uid() directly and stores per-operation outcomes in processed_operations
-- so retries never double-deduct or alter prior results.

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

  -- 3. Lock and validate all allocated pantry lots before mutating any row
  for v_alloc in select * from jsonb_array_elements(coalesce(p_lot_allocations, '[]'::jsonb))
  loop
    v_lot_id := v_alloc->>'pantryLotId';
    v_deduct := (v_alloc->>'deductedMillis')::bigint;

    select id, quantity_millis, is_deleted
      into v_lot
      from public.pantry_lots
     where id = v_lot_id
       and owner_id = v_owner
     for update;

    if not found or v_lot.is_deleted or v_lot.quantity_millis < v_deduct then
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

  -- 4. Apply deductions, cooking_event, stock_movements, and meal_entry update atomically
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

    update public.pantry_lots
       set quantity_millis = quantity_millis - v_deduct,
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
    update public.pantry_lots
       set quantity_millis = quantity_millis + (-v_mov.delta_millis),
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

grant execute on function public.rpc_sync_cook_confirm(text, text, jsonb, jsonb) to authenticated;
grant execute on function public.rpc_sync_cook_undo(text, text, text) to authenticated;
