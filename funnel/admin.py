from django.contrib import admin

from funnel.models import Event, WeeklySummary


@admin.register(Event)
class EventAdmin(admin.ModelAdmin):
    list_display = ('created_at', 'user', 'name', 'props')
    list_filter = ('name',)
    search_fields = ('user__id', 'user__username')
    date_hierarchy = 'created_at'
    raw_id_fields = ('user',)
    readonly_fields = ('user', 'name', 'created_at', 'props', 'dedupe_key')


@admin.register(WeeklySummary)
class WeeklySummaryAdmin(admin.ModelAdmin):
    list_display = ('week_ending', 'sent_at')
    readonly_fields = ('week_ending', 'sent_at', 'text')
