window.CheongchunCampus = window.CheongchunCampus || {};
window.CheongchunCampus.services = window.CheongchunCampus.services || {};

window.CheongchunCampus.services.submitApplication =
  async function submitApplication(payload, filesByField = {}) {
    const { supabaseConfig } = window.CheongchunCampus.config;
    const client = window.CheongchunCampus.services.getSupabaseClient();

    if (!(await window.CheongchunCampus.services.isApplicationOpen())) {
      throw new Error("현재 신청 기간이 아닙니다.");
    }

    if (!client) {
      throw new Error("신청 서비스를 확인할 수 없습니다.");
    }

    const payloadWithFiles = {
      ...payload,
      uploaded_files: await uploadApplicationFiles(
        client,
        supabaseConfig.applicationFilesBucket,
        payload,
        filesByField
      ),
    };
    const selectedDate = await findSelectedDate(client, payload);

    const { error } = await client
      .from(supabaseConfig.applicationSubmissionsTable)
      .insert({
        payload: payloadWithFiles,
        date_id: selectedDate?.id || null,
        name: payload.name,
        phone: payload.phone,
        applicant_name: payload.name,
        applicant_phone: payload.phone,
        kakao_id: payload.kakao_id,
        gender: payload.gender,
        birth_year: payload.birth_year ? Number(payload.birth_year) : null,
        region: payload.region,
        school: payload.school,
        major: payload.major,
        residence: payload.residence,
        job: payload.job,
        height: toNullableNumber(payload.height),
        weight: toNullableNumber(payload.weight),
        smoking: payload.smoking,
        program_type: payload.program_type,
        matching_status:
          payload.program_type === "1:1 카톡 소개팅" ? "unmatched" : null,
        preferred_date: payload.preferred_date,
        companion_name: payload.companion_name,
        preferred_age: payload.preferred_age,
        avoided_age: payload.avoided_age,
        avoided_person: payload.avoided_person,
        ideal_type: payload.ideal_type,
        self_intro: payload.self_intro,
        drink: payload.drink,
        drink_temperature: payload.drink_temperature,
        privacy_confirmed: Boolean(payload.privacy_confirmed),
        student_status_confirmed: Boolean(payload.student_status_confirmed),
        after_meeting_confirmed: Boolean(payload.after_meeting_confirmed),
        refund_confirmed: Boolean(payload.refund_confirmed),
        kakao_required_confirmed: Boolean(payload.kakao_required_confirmed),
        employment_files:
          payloadWithFiles.uploaded_files?.employment_file_names || [],
        profile_photos: payloadWithFiles.uploaded_files?.profile_photo_names || [],
        selection_status: "pending",
      });

    if (error) {
      throw error;
    }

    return { stored: true };
  };

window.CheongchunCampus.services.isApplicationOpen =
  async function isApplicationOpen() {
    const { supabaseConfig } = window.CheongchunCampus.config;
    const client = window.CheongchunCampus.services.getSupabaseClient();

    if (!client) {
      return false;
    }

    try {
      const { data, error } = await client
        .from(supabaseConfig.siteSettingsTable)
        .select("enabled")
        .eq("key", "application_open")
        .maybeSingle();

      if (error) {
        throw error;
      }

      return data?.enabled === true;
    } catch (error) {
      console.warn(
        "Application availability check failed. Closing applications.",
        error
      );
      return false;
    }
  };

window.CheongchunCampus.services.getApplicationDates =
  async function getApplicationDates() {
    const { supabaseConfig } = window.CheongchunCampus.config;
    const client = window.CheongchunCampus.services.getSupabaseClient();

    if (!client) {
      return [];
    }

    const { data, error } = await client
      .from(supabaseConfig.datesTable)
      .select("id,title,event_date")
      .eq("is_active", true)
      .eq("program_type", "다대다 로테이션 소개팅")
      .order("display_order", { ascending: true })
      .order("created_at", { ascending: true });

    if (error) {
      throw error;
    }

    return (data || []).map((date) => ({
      value: date.event_date,
      label: date.title || date.event_date,
      date_id: date.id,
    }));
  };

async function findSelectedDate(client, payload) {
  const { supabaseConfig } = window.CheongchunCampus.config;

  if (
    payload.program_type !== "다대다 로테이션 소개팅" ||
    !payload.preferred_date
  ) {
    return null;
  }

  const { data, error } = await client
    .from(supabaseConfig.datesTable)
    .select("id,event_date")
    .eq("program_type", "다대다 로테이션 소개팅")
    .eq("event_date", payload.preferred_date)
    .maybeSingle();

  if (error) {
    throw error;
  }

  return data;
}

function toNullableNumber(value) {
  if (value === undefined || value === null || value === "") {
    return null;
  }

  const numberValue = Number(value);
  return Number.isFinite(numberValue) ? numberValue : null;
}

function sanitizeFileName(fileName) {
  return fileName
    .normalize("NFKD")
    .replace(/[^\w.\-]+/g, "-")
    .replace(/-+/g, "-")
    .replace(/^-|-$/g, "")
    .toLowerCase();
}

function getUploadPath(payload, fieldName, file) {
  const submittedAt = new Date().toISOString().replace(/[:.]/g, "-");
  const applicant = sanitizeFileName(payload.name || "unknown");
  const uniqueId =
    window.crypto?.randomUUID?.() ||
    `${Date.now()}-${Math.random().toString(16).slice(2)}`;
  const safeFileName = sanitizeFileName(file.name || "upload");

  return `${submittedAt}/${applicant}/${fieldName}/${uniqueId}-${safeFileName}`;
}

async function uploadApplicationFiles(client, bucket, payload, filesByField) {
  const uploadedFiles = {};

  for (const [fieldName, fieldFiles] of Object.entries(filesByField)) {
    const uploadedFieldFiles = [];

    for (const file of fieldFiles) {
      const path = getUploadPath(payload, fieldName, file);
      const { error } = await client.storage.from(bucket).upload(path, file, {
        cacheControl: "3600",
        upsert: false,
      });

      if (error) {
        throw error;
      }

      uploadedFieldFiles.push({
        bucket,
        path,
        name: file.name,
        size: file.size,
        type: file.type,
      });
    }

    uploadedFiles[fieldName] = uploadedFieldFiles;
  }

  return uploadedFiles;
}
