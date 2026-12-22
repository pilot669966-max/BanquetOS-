plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Flutter встраивает абсолютный путь к dart_plugin_registrant.dart в libapp.so.
// Регистрируем .dart_tool/flutter_build как служебный пакет, чтобы компилятор
// использовал package:-URI и путь разработчика не попадал в бинарник.
val patchDartRegistrantPackage by tasks.registering {
    outputs.upToDateWhen { false }
    doLast {
        val packageConfig = rootProject.projectDir.parentFile.resolve(".dart_tool/package_config.json")
        if (!packageConfig.exists()) return@doLast
        @Suppress("UNCHECKED_CAST")
        val json = groovy.json.JsonSlurper().parse(packageConfig) as MutableMap<String, Any?>
        @Suppress("UNCHECKED_CAST")
        val packages = json["packages"] as MutableList<MutableMap<String, Any?>>
        val name = "flutter_build_registrant"
        if (packages.none { it["name"] == name }) {
            packages.add(mutableMapOf(
                "name" to name,
                "rootUri" to "flutter_build",
                "packageUri" to "./",
                "languageVersion" to "3.0",
            ))
            packageConfig.writeText(groovy.json.JsonOutput.prettyPrint(groovy.json.JsonOutput.toJson(json)))
        }
    }
}

tasks.configureEach {
    if (name.startsWith("compileFlutterBuild")) {
        dependsOn(patchDartRegistrantPackage)
    }
}

// Release-подпись берётся только из переменных окружения/CI.
// Ключи и пароли в репозиторий не коммитятся.
val releaseKeystorePath: String? = System.getenv("ANDROID_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val releaseKeystorePassword: String? = System.getenv("ANDROID_KEYSTORE_PASSWORD")?.takeIf { it.isNotBlank() }
val releaseKeyAlias: String? = System.getenv("ANDROID_KEY_ALIAS")?.takeIf { it.isNotBlank() }
val releaseKeyPassword: String? = System.getenv("ANDROID_KEY_PASSWORD")?.takeIf { it.isNotBlank() }
val hasReleaseSigning = listOf(
    releaseKeystorePath,
    releaseKeystorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
).all { it != null }
// Проверяем только при сборке release-варианта, чтобы не ломать debug-сборки.
val isReleaseBuildRequested = gradle.startParameter.taskNames.any { fullName ->
    val name = fullName.substringAfterLast(':')
    name.contains("Release", ignoreCase = true) || name in setOf("build", "assemble", "bundle")
}

android {
    namespace = "by.chefbook.chef_book"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "by.chefbook.chef_book"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseKeystorePath!!)
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // При отсутствии секретов release-сборка падает с понятной ошибкой,
            // а не подписывается debug-ключом.
            if (isReleaseBuildRequested && !hasReleaseSigning) {
                throw GradleException(
                    "Release-подпись не настроена. Задайте переменные окружения " +
                        "ANDROID_KEYSTORE_PATH, ANDROID_KEYSTORE_PASSWORD, " +
                        "ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD."
                )
            }
            if (isReleaseBuildRequested && !file(releaseKeystorePath!!).exists()) {
                throw GradleException(
                    "Release-keystore не найден по пути из ANDROID_KEYSTORE_PATH: $releaseKeystorePath"
                )
            }
            signingConfig = if (hasReleaseSigning) signingConfigs.getByName("release") else null
            // Обфускация и удаление неиспользуемых ресурсов/кода в релизе.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
