// Supabase Edge Function: suggest-recipe (F05.2)
// Authenticates user JWT, validates AI request contract v1, enforces per-user
// rate limit, streams structured JSON from Google Gemini API, and forwards SSE
// events (`progress`, `delta`, `result`, `done`, `error`) to the Flutter app.

export {};

// Supabase provides Deno at runtime. These types are for local TypeScript editors.
declare const Deno: {
  env: { get(name: string): string | undefined };
  serve(handler: (request: Request) => Response | Promise<Response>): unknown;
};

const corsHeaders: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

interface AvailableIngredient {
  ingredientId: string;
  name: string;
  quantity: number;
  unit: string;
}

interface SuggestRecipeRequest {
  contractVersion?: number;
  servings: number;
  maxMinutes: number;
  availableIngredients: AvailableIngredient[];
  dietaryPreference?: string;
  excludedIngredients?: string[];
  note?: string;
}

interface RateBucket {
  timestamps: number[];
}

const rateBuckets = new Map<string, RateBucket>();

function jsonError(
  status: number,
  code: string,
  message: string,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify({ code, message }), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json; charset=utf-8",
      ...extraHeaders,
    },
  });
}

function formatSseEvent(event: string, payload: unknown): string {
  return `event: ${event}\ndata: ${JSON.stringify(payload)}\n\n`;
}

function checkRateLimit(userId: string, limitPerMinute: number): boolean {
  const now = Date.now();
  const windowStart = now - 60_000;
  const bucket = rateBuckets.get(userId) ?? { timestamps: [] };
  bucket.timestamps = bucket.timestamps.filter((ts) => ts > windowStart);
  if (bucket.timestamps.length >= limitPerMinute) {
    rateBuckets.set(userId, bucket);
    return false;
  }
  bucket.timestamps.push(now);
  rateBuckets.set(userId, bucket);
  return true;
}

function validateRequest(body: unknown): {
  ok: true;
  data: SuggestRecipeRequest;
} | {
  ok: false;
  message: string;
} {
  if (!body || typeof body !== "object") {
    return { ok: false, message: "Payload JSON không hợp lệ." };
  }
  const req = body as Record<string, unknown>;
  const servings = Number(req.servings);
  const maxMinutes = Number(req.maxMinutes);

  if (!Number.isInteger(servings) || servings < 1 || servings > 20) {
    return { ok: false, message: "Số người ăn phải là số nguyên từ 1 đến 20." };
  }
  if (!Number.isInteger(maxMinutes) || maxMinutes < 1 || maxMinutes > 480) {
    return {
      ok: false,
      message: "Thời gian nấu tối đa phải từ 1 đến 480 phút.",
    };
  }
  if (!Array.isArray(req.availableIngredients)) {
    return {
      ok: false,
      message: "Trường availableIngredients phải là danh sách.",
    };
  }
  const dietaryPreference = typeof req.dietaryPreference === "string"
    ? req.dietaryPreference.trim()
    : "";
  if (req.availableIngredients.length === 0 && dietaryPreference.length === 0) {
    return {
      ok: false,
      message:
        "Vui lòng cung cấp ít nhất 1 nguyên liệu hoặc yêu cầu ăn uống.",
    };
  }

  const availableIngredients: AvailableIngredient[] = [];
  for (const item of req.availableIngredients) {
    if (!item || typeof item !== "object") {
      return { ok: false, message: "Nguyên liệu đầu vào không hợp lệ." };
    }
    const obj = item as Record<string, unknown>;
    const name = typeof obj.name === "string" ? obj.name.trim() : "";
    const unit = typeof obj.unit === "string" ? obj.unit.trim() : "";
    const ingredientId = typeof obj.ingredientId === "string"
      ? obj.ingredientId.trim()
      : "";
    const quantity = Number(obj.quantity);
    if (!name || !unit || !Number.isFinite(quantity) || quantity <= 0) {
      return {
        ok: false,
        message: "Mỗi nguyên liệu cần có tên, đơn vị và số lượng > 0.",
      };
    }
    availableIngredients.push({ ingredientId, name, quantity, unit });
  }

  const excludedIngredients = Array.isArray(req.excludedIngredients)
    ? req.excludedIngredients
      .filter((x): x is string => typeof x === "string")
      .map((x) => x.trim())
      .filter((x) => x.length > 0)
    : [];

  const note = typeof req.note === "string" ? req.note.trim() : undefined;

  return {
    ok: true,
    data: {
      contractVersion: Number(req.contractVersion ?? 1),
      servings,
      maxMinutes,
      availableIngredients,
      dietaryPreference: dietaryPreference || undefined,
      excludedIngredients,
      note: note || undefined,
    },
  };
}

const geminiResponseSchema = {
  type: "OBJECT",
  properties: {
    name: { type: "STRING" },
    servings: { type: "INTEGER" },
    estimatedMinutes: { type: "INTEGER" },
    summary: { type: "STRING" },
    dietaryTags: {
      type: "ARRAY",
      items: { type: "STRING" },
    },
    ingredients: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          matchedIngredientId: { type: "STRING", nullable: true },
          name: { type: "STRING" },
          quantity: { type: "NUMBER" },
          unit: { type: "STRING" },
          isOptional: { type: "BOOLEAN" },
          note: { type: "STRING", nullable: true },
        },
        required: ["name", "quantity", "unit", "isOptional"],
      },
    },
    missingIngredients: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          ingredientId: { type: "STRING", nullable: true },
          name: { type: "STRING" },
          missingQuantity: { type: "NUMBER" },
          unit: { type: "STRING" },
          missingStatus: {
            type: "STRING",
            enum: ["partial", "full"],
          },
        },
        required: ["name", "missingQuantity", "unit", "missingStatus"],
      },
    },
    steps: {
      type: "ARRAY",
      items: { type: "STRING" },
    },
  },
  required: [
    "name",
    "servings",
    "estimatedMinutes",
    "ingredients",
    "missingIngredients",
    "steps",
  ],
};

function buildPrompt(input: SuggestRecipeRequest): string {
  const pantryLines = input.availableIngredients.length === 0
    ? "- Không có nguyên liệu chọn sẵn từ kho."
    : input.availableIngredients
      .map(
        (i) =>
          `- ${i.name} (id: ${i.ingredientId || "custom"}): ${i.quantity} ${i.unit}`,
      )
      .join("\n");

  const excludedText =
    input.excludedIngredients && input.excludedIngredients.length > 0
      ? input.excludedIngredients.join(", ")
      : "Không có";

  return [
    "Bạn là trợ lý đầu bếp tiếng Việt cho ứng dụng Sổ Tay Món Ăn.",
    "Hãy gợi ý ĐÚNG 1 món ăn thực tế, phù hợp với thông tin sau:",
    `- Số người ăn: ${input.servings}`,
    `- Thời gian nấu tối đa: ${input.maxMinutes} phút (estimatedMinutes phải <= ${input.maxMinutes})`,
    `- Yêu cầu / sở thích ăn uống: ${input.dietaryPreference ?? "Không có"}`,
    `- Nguyên liệu / thành phần TUYỆT ĐỐI TRÁNH: ${excludedText}`,
    input.note ? `- Ghi chú thêm: ${input.note}` : "",
    "Nguyên liệu hiện có trong kho:",
    pantryLines,
    "",
    "Quy tắc bắt buộc:",
    "1. Chỉ dùng mã đơn vị chuẩn: g, kg, ml, l, tbsp, tsp, piece, fruit, clove, bunch, pack, slice, can.",
    "2. Nếu món dùng nguyên liệu đã có trong kho, điền matchedIngredientId đúng với id trong danh sách kho.",
    "3. Nếu món cần thêm nguyên liệu chưa có hoặc không đủ so với kho, liệt kê vào missingIngredients với missingQuantity (> 0), unit và missingStatus ('full' nếu kho chưa có, 'partial' nếu kho có nhưng thiếu). Nếu đủ hết thì missingIngredients là [].",
    "4. Tuyệt đối KHÔNG chứa bất kỳ thành phần nào thuộc danh sách tránh trong tên món, nguyên liệu hay các bước nấu.",
    "5. Viết toàn bộ nội dung món ăn bằng tiếng Việt tự nhiên, rõ ràng.",
  ]
    .filter(Boolean)
    .join("\n");
}

async function verifyUserJwt(authHeader: string | null): Promise<{
  ok: true;
  userId: string;
} | {
  ok: false;
  message: string;
}> {
  if (!authHeader || !authHeader.startsWith("Bearer ")) {
    return { ok: false, message: "Thiếu token xác thực Bearer." };
  }
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!supabaseUrl || !supabaseAnonKey) {
    return { ok: false, message: "Thiếu cấu hình SUPABASE_URL/ANON_KEY." };
  }

  const res = await fetch(`${supabaseUrl}/auth/v1/user`, {
    method: "GET",
    headers: {
      Authorization: authHeader,
      apikey: supabaseAnonKey,
    },
  });
  if (!res.ok) {
    return { ok: false, message: "Phiên đăng nhập không hợp lệ hoặc hết hạn." };
  }
  const user = await res.json();
  if (!user || typeof user.id !== "string") {
    return { ok: false, message: "Không xác định được tài khoản người dùng." };
  }
  return { ok: true, userId: user.id };
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return jsonError(405, "method_not_allowed", "Chỉ hỗ trợ phương thức POST.");
  }

  const auth = await verifyUserJwt(req.headers.get("Authorization"));
  if (auth.ok === false) {
    return jsonError(401, "unauthorized", auth.message);
  }

  const limitPerMin = Number(Deno.env.get("AI_RATE_LIMIT_PER_MIN") ?? "10");
  if (!checkRateLimit(auth.userId, Number.isFinite(limitPerMin) ? limitPerMin : 10)) {
    return jsonError(
      429,
      "rate_limited",
      "Bạn đã gửi quá nhiều yêu cầu AI. Vui lòng thử lại sau ít phút.",
      { "Retry-After": "60" },
    );
  }

  let rawBody: unknown;
  try {
    rawBody = await req.json();
  } catch {
    return jsonError(400, "invalid_json", "Không đọc được nội dung JSON gửi lên.");
  }

  const validated = validateRequest(rawBody);
  if (validated.ok === false) {
    return jsonError(400, "invalid_request", validated.message);
  }

  const geminiApiKey = Deno.env.get("GEMINI_API_KEY");
  if (!geminiApiKey) {
    return jsonError(
      503,
      "missing_server_secret",
      "Máy chủ chưa cấu hình GEMINI_API_KEY.",
    );
  }

  const model = Deno.env.get("GEMINI_MODEL") ?? "gemini-3.8-flash";
  const upstreamUrl =
    `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(model)}:streamGenerateContent?alt=sse`;

  const upstreamAbort = new AbortController();
  const timeoutId = setTimeout(() => upstreamAbort.abort("timeout"), 45_000);
  const onClientAbort = () => upstreamAbort.abort("client_disconnected");
  req.signal.addEventListener("abort", onClientAbort, { once: true });

  const startedAt = Date.now();
  const encoder = new TextEncoder();

  const stream = new ReadableStream<Uint8Array>({
    async start(controller) {
      const enqueue = (event: string, payload: unknown) => {
        try {
          controller.enqueue(encoder.encode(formatSseEvent(event, payload)));
        } catch {
          // Stream already closed by client.
        }
      };

      try {
        enqueue("progress", {
          message: "Đang gửi yêu cầu tới trợ lý AI...",
          progress: 0.1,
        });

        const geminiRes = await fetch(upstreamUrl, {
          method: "POST",
          signal: upstreamAbort.signal,
          headers: {
            "Content-Type": "application/json",
            "x-goog-api-key": geminiApiKey,
          },
          body: JSON.stringify({
            contents: [
              {
                role: "user",
                parts: [{ text: buildPrompt(validated.data) }],
              },
            ],
            generationConfig: {
              temperature: 0.4,
              responseMimeType: "application/json",
              responseSchema: geminiResponseSchema,
            },
          }),
        });

        if (!geminiRes.ok || !geminiRes.body) {
          const errText = await geminiRes.text().catch(() => "");
          const isRateLimit = geminiRes.status === 429;
          enqueue("error", {
            code: isRateLimit ? "upstream_rate_limited" : "upstream_error",
            message: isRateLimit
              ? "Dịch vụ AI đang quá tải, vui lòng thử lại sau."
              : `Lỗi từ dịch vụ AI (${geminiRes.status}): ${errText.slice(0, 200)}`,
            retryable: true,
          });
          controller.close();
          return;
        }

        enqueue("progress", {
          message: "Đang nhận gợi ý món ăn...",
          progress: 0.35,
        });

        const reader = geminiRes.body.getReader();
        const decoder = new TextDecoder();
        let sseBuffer = "";
        let accumulatedJson = "";

        while (true) {
          const { value, done } = await reader.read();
          if (done) break;
          sseBuffer += decoder.decode(value, { stream: true })
            .replaceAll("\r\n", "\n")
            .replaceAll("\r", "\n");

          let sep = sseBuffer.indexOf("\n\n");
          while (sep !== -1) {
            const frame = sseBuffer.slice(0, sep);
            sseBuffer = sseBuffer.slice(sep + 2);
            const dataLines = frame
              .split("\n")
              .filter((line) => line.startsWith("data:"))
              .map((line) => line.slice(5).trimStart());

            if (dataLines.length > 0) {
              const rawData = dataLines.join("\n").trim();
              if (rawData && rawData !== "[DONE]") {
                try {
                  const parsed = JSON.parse(rawData) as {
                    candidates?: Array<{
                      content?: { parts?: Array<{ text?: string }> };
                    }>;
                  };
                  const parts = parsed.candidates?.[0]?.content?.parts ?? [];
                  for (const part of parts) {
                    if (typeof part.text === "string" && part.text.length > 0) {
                      accumulatedJson += part.text;
                      enqueue("delta", { textChunk: part.text });
                    }
                  }
                } catch {
                  // Ignore partial non-JSON keepalive frames.
                }
              }
            }
            sep = sseBuffer.indexOf("\n\n");
          }
        }

        if (!accumulatedJson.trim()) {
          enqueue("error", {
            code: "empty_ai_response",
            message: "AI không trả về dữ liệu món ăn.",
            retryable: true,
          });
          controller.close();
          return;
        }

        let dish: Record<string, unknown>;
        try {
          dish = JSON.parse(accumulatedJson) as Record<string, unknown>;
        } catch {
          enqueue("error", {
            code: "invalid_ai_json",
            message: "Kết quả AI trả về chưa hoàn chỉnh hoặc sai định dạng JSON.",
            retryable: true,
          });
          controller.close();
          return;
        }

        enqueue("result", { dish });
        enqueue("done", {
          model,
          latencyMs: Date.now() - startedAt,
        });
        controller.close();
      } catch (err) {
        if (upstreamAbort.signal.aborted) {
          const reason = String(upstreamAbort.signal.reason ?? "");
          if (reason === "timeout") {
            enqueue("error", {
              code: "timeout",
              message: "Yêu cầu AI quá thời gian chờ, vui lòng thử lại.",
              retryable: true,
            });
          }
        } else {
          enqueue("error", {
            code: "stream_error",
            message: `Lỗi kết nối AI: ${err instanceof Error ? err.message : String(err)}`,
            retryable: true,
          });
        }
        try {
          controller.close();
        } catch {
          // Already closed.
        }
      } finally {
        clearTimeout(timeoutId);
        req.signal.removeEventListener("abort", onClientAbort);
      }
    },
    cancel() {
      upstreamAbort.abort("client_cancelled");
    },
  });

  return new Response(stream, {
    status: 200,
    headers: {
      ...corsHeaders,
      "Content-Type": "text/event-stream; charset=utf-8",
      "Cache-Control": "no-cache, no-transform",
      Connection: "keep-alive",
    },
  });
});
