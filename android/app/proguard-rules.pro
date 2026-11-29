# kotlinx.serialization ships its own consumer rules; keep our DTOs' generated serializers.
-keep,includedescriptorclasses class app.subwallet.**$$serializer { *; }
-keepclassmembers class app.subwallet.** { *** Companion; }
-keepclasseswithmembers class app.subwallet.** { kotlinx.serialization.KSerializer serializer(...); }
