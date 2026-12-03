import com.android.build.api.artifact.SingleArtifact
import groovy.json.JsonOutput
import groovy.json.JsonSlurper
import java.util.Properties
import javax.inject.Inject

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeys = Properties()
val releaseKeysFile = rootProject.file("key.properties")
if (releaseKeysFile.isFile) {
    releaseKeysFile.inputStream().use { releaseKeys.load(it) }
}

abstract class TrimFlutterNativeAssets @Inject constructor(
    private val fileSystem: FileSystemOperations,
) : DefaultTask() {
    @get:InputDirectory
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val inputAssets: DirectoryProperty

    @get:OutputDirectory
    abstract val outputAssets: DirectoryProperty

    @TaskAction
    fun trim() {
        fileSystem.sync {
            from(inputAssets)
            into(outputAssets)
        }

        val manifest = outputAssets.file("flutter_assets/NativeAssetsManifest.json").get().asFile
        val json = JsonSlurper().parse(manifest) as Map<*, *>
        val targets = json["native-assets"] as Map<*, *>
        val filteredTargets = targets.mapValues { (target, assets) ->
            if ((target as String).startsWith("android_")) {
                (assets as Map<*, *>).filterKeys { it != "package:cnativeapi/cnativeapi.dart" }
            } else {
                assets
            }
        }
        manifest.writeText(JsonOutput.toJson(json + ("native-assets" to filteredTargets)))
    }
}

android {
    namespace = "com.deskbtm.musaic"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.deskbtm.musaic"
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
        create("release") {
            storeFile = releaseKeys.getProperty("storeFile")?.let { rootProject.file(it) }
            storePassword = releaseKeys.getProperty("storePassword")
            keyAlias = releaseKeys.getProperty("keyAlias")
            keyPassword = releaseKeys.getProperty("keyPassword")
        }
    }

    buildTypes {
        if (providers.gradleProperty("musaicPerformanceTest").orNull == "true") {
            getByName("profile").applicationIdSuffix = ".performance"
        }
        getByName("debug") {
            applicationIdSuffix = ".debug"
        }
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        // The desktop tray and shortcut code never calls nativeapi on Android.
        variant.packaging.jniLibs.excludes.add("**/libcnativeapi.so")
        val variantName = variant.name.replaceFirstChar { it.uppercaseChar() }
        val trimNativeAssets = tasks.register<TrimFlutterNativeAssets>("trim${variantName}FlutterNativeAssets")
        variant.artifacts.use(trimNativeAssets)
            .wiredWithDirectories(TrimFlutterNativeAssets::inputAssets, TrimFlutterNativeAssets::outputAssets)
            .toTransform(SingleArtifact.ASSETS)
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

dependencies {
    implementation("androidx.webkit:webkit:1.15.0")
}
