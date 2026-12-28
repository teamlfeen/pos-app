// نير باي Terminal SDK (TAS-4030): مستودعها خاص برمز تعطيه نير باي، في android/local.properties (nearpay.token) أو NEARPAY_MAVEN_TOKEN.
// بلا رمز يُبنى التطبيق بالبديل (src/nearpayStub) فيظهر «الدفع بالجوال غير متاح في هذه النسخة» وتبقى طرق الدفع الأخرى.
val nearpayToken: String? = run {
    val p = java.util.Properties()
    val f = rootProject.file("local.properties")
    if (f.exists()) f.inputStream().use { p.load(it) }
    p.getProperty("nearpay.token") ?: System.getenv("NEARPAY_MAVEN_TOKEN")
}?.takeIf { it.isNotBlank() }
extra["nearpayToken"] = nearpayToken

allprojects {
    repositories {
        google()
        mavenCentral()
        if (nearpayToken != null) {
            maven(url = "https://developer.huawei.com/repo/")
            maven {
                url = uri("https://git.nearpay.io/api/v4/projects/165/packages/maven")
                credentials(HttpHeaderCredentials::class) {
                    name = "Private-Token"
                    value = nearpayToken
                }
                authentication {
                    create<HttpHeaderAuthentication>("header")
                }
            }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
