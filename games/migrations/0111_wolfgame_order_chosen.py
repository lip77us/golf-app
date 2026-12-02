from django.db import migrations, models


class Migration(migrations.Migration):
    """Wolf: has the group chosen who is Wolf first?

    Games that already exist keep behaving as they did, so the column is added
    TRUE and the model default (False) applies to games created from now on.
    """

    dependencies = [
        ('games', '0110_fourballgame_drive_rule_fourballgame_drives_required'),
    ]

    operations = [
        migrations.AddField(
            model_name='wolfgame',
            name='order_chosen',
            field=models.BooleanField(default=True),
        ),
        migrations.AlterField(
            model_name='wolfgame',
            name='order_chosen',
            field=models.BooleanField(default=False),
        ),
    ]
