#include <jni.h>
#include <rime_api.h>
#include <string>
#include <vector>
#include "gram_asset.h"
// Java serializes every JNI call on the RimeEngine class monitor.
static RimeApi* api = nullptr;
static std::string shared_path, user_path;
extern "C" JNIEXPORT jlong JNICALL
Java_app_vvhisper_keyboard_RimeEngine_create(JNIEnv* env, jclass, jstring shared, jstring user, jstring schema) {
  if (!api) {
    const char* s = env->GetStringUTFChars(shared, nullptr);
    const char* u = env->GetStringUTFChars(user, nullptr);
    shared_path = s; user_path = u;
    env->ReleaseStringUTFChars(shared, s); env->ReleaseStringUTFChars(user, u);
    api = rime_get_api();
    RIME_STRUCT(RimeTraits, traits);
    traits.shared_data_dir = shared_path.c_str(); traits.user_data_dir = user_path.c_str();
    traits.app_name = "rime.vvhisper"; traits.distribution_name = "vvhisper";
    traits.distribution_code_name = "vvhisper"; traits.distribution_version = "1.0";
    traits.min_log_level = 3; traits.log_dir = "";
    api->setup(&traits); api->initialize(&traits);
  }
  // Typing sessions may use a learning or fuzzy variant; repair probes pass the
  // static schema so speculative commits are never learned.
  const char* name = env->GetStringUTFChars(schema, nullptr);
  std::string schema_id = name;
  env->ReleaseStringUTFChars(schema, name);
  auto session = api->create_session();
  if (!session || !(api->select_schema(session, schema_id.c_str()) || api->select_schema(session, "vvhisper_pinyin"))) {
    if (session) api->destroy_session(session);
    return 0;
  }
  api->set_option(session, "ascii_mode", False);
  return static_cast<jlong>(session);
}
static void feed(RimeSessionId id, const char* input) {
  std::string current = api->get_input(id) ? api->get_input(id) : "";
  std::string next(input);
  if (current == next) return;
  // A fresh correction session has no selected segments to preserve. Parse
  // the suffix once instead of recomputing every prefix on the IME thread.
  if (current.empty() && next.size() > 1 && api->set_input(id, input)) return;
  if (next.rfind(current, 0) == 0) {
    for (size_t i=current.size();i<next.size();++i) api->process_key(id,next[i],0);
  } else if (current.rfind(next, 0) == 0) {
    for(size_t i=next.size();i<current.size();++i) api->process_key(id,0xff08,0);
  } else {
    api->clear_composition(id);
    for(unsigned char key: next) api->process_key(id,key,0);
  }
}
// Return UTF-8 as byte arrays: JNI modified UTF-8 cannot represent supplementary Han.
static jobjectArray strings(JNIEnv* env, const std::vector<std::string>& values) {
  auto result = env->NewObjectArray(values.size(), env->FindClass("[B"), nullptr);
  for (size_t i=0; i<values.size(); ++i) {
    auto bytes = env->NewByteArray(values[i].size());
    env->SetByteArrayRegion(bytes, 0, values[i].size(), reinterpret_cast<const jbyte*>(values[i].data()));
    env->SetObjectArrayElement(result, i, bytes); env->DeleteLocalRef(bytes);
  }
  return result;
}
extern "C" JNIEXPORT jobjectArray JNICALL
Java_app_vvhisper_keyboard_RimeEngine_query(JNIEnv* env, jclass, jlong handle, jstring input, jint limit) {
  auto id = static_cast<RimeSessionId>(handle);
  const char* raw=env->GetStringUTFChars(input,nullptr); feed(id,raw); env->ReleaseStringUTFChars(input,raw);
  std::vector<std::string> values;
  RIME_STRUCT(RimeContext, context);
  std::string preedit;
  if(api->get_context(id,&context)) {
    if(context.composition.preedit) preedit=context.composition.preedit;
    api->free_context(&context);
  }
  values.push_back(preedit);
  RimeCandidateListIterator it{};
  if (api->candidate_list_from_index(id,&it,0)) {
    while (values.size()<=static_cast<size_t>(limit) && api->candidate_list_next(&it))
      values.emplace_back(it.candidate.text ? it.candidate.text : "");
    api->candidate_list_end(&it);
  }
  return strings(env, values);
}
extern "C" JNIEXPORT jobjectArray JNICALL
Java_app_vvhisper_keyboard_RimeEngine_select(JNIEnv* env, jclass, jlong handle, jstring input, jint index) {
  auto id=static_cast<RimeSessionId>(handle);
  const char* raw=env->GetStringUTFChars(input,nullptr); feed(id,raw); env->ReleaseStringUTFChars(input,raw);
  api->select_candidate(id,index);
  std::string committed;
  RIME_STRUCT(RimeCommit, commit);
  if(api->get_commit(id,&commit)) { if(commit.text) committed=commit.text; api->free_commit(&commit); }
  RIME_STRUCT(RimeContext, context);
  std::string preedit;
  if(api->get_context(id,&context)) {
    if(context.composition.preedit) preedit=context.composition.preedit;
    api->free_context(&context);
  }
  const char* remaining=api->get_input(id);
  return strings(env,{committed,remaining?remaining:"",preedit});
}
extern "C" JNIEXPORT void JNICALL
Java_app_vvhisper_keyboard_RimeEngine_destroy(JNIEnv*, jclass, jlong handle) {
  if(api && handle) api->destroy_session(static_cast<RimeSessionId>(handle));
}

extern "C" JNIEXPORT jboolean JNICALL
Java_app_vvhisper_keyboard_RimeEngine_attachGrammar(JNIEnv*, jclass, jint fd, jlong offset, jlong length) {
  return attach_grammar(fd, offset, static_cast<size_t>(length));
}

// An unhandled Return clears Rime's commit history, which the grammar reads as
// preceding text. Only valid without a composition; nothing is committed.
extern "C" JNIEXPORT void JNICALL
Java_app_vvhisper_keyboard_RimeEngine_forget(JNIEnv*, jclass, jlong handle) {
  if(api && handle) api->process_key(static_cast<RimeSessionId>(handle),0xff0d,0);
}

extern "C" JNIEXPORT void JNICALL
Java_app_vvhisper_keyboard_RimeEngine_clear(JNIEnv*, jclass, jlong handle) {
  if(api && handle) api->clear_composition(static_cast<RimeSessionId>(handle));
}
