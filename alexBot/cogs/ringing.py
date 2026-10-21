import asyncio

import discord
from discord import app_commands
from sqlalchemy import select

from alexBot import database as db
from alexBot.tools import Cog

RING_COUNT = 4
RING_DELAY = 4.0


def mk_callback(task: asyncio.Task):
    async def callback(interaction: discord.Interaction):
        task.cancel()
        await interaction.response.send_message("canceled ringing", ephemeral=True)

    return callback


class Ringing(Cog):
    class CancelableTaskView(discord.ui.View):
        def __init__(self, task: asyncio.Task):
            super().__init__(timeout=240)
            btn = discord.ui.Button(label="cancel", style=discord.ButtonStyle.danger)
            btn.callback = mk_callback(task)
            self.add_item(btn)

    @app_commands.command()
    @app_commands.guild_only()
    async def ring(self, interaction: discord.Interaction, target: discord.Member):
        """Alerts another member of the server that you want someone to talk to. requires that you're in a voice channel."""
        if not interaction.user.voice:
            await interaction.response.send_message(
                "cannot ring: you are not in a voice channel", ephemeral=True
            )
            return

        if target.voice:
            await interaction.response.send_message(
                "cannot ring: they are already in voice", ephemeral=True
            )
            return
        uc = None
        async with db.async_session() as session:
            uc = await session.scalar(
                select(db.UserConfig).where(db.UserConfig.userId == target.id)
            )
            if not uc:
                # create one
                uc = db.UserConfig(userId=target.id)
                session.add(uc)
                await session.commit()

            if not uc.ringable:
                await interaction.response.send_message(
                    "cannot ring: they do not want to be rung", ephemeral=True
                )
                return

            task = asyncio.create_task(
                self.doRing(interaction.user, target, interaction.channel)
            )
            msg = (
                "ringing..."
                if uc.hasBeenRung
                else "ringing... use `/config user set ringable false` to disallow this feature"
            )
            await interaction.response.send_message(
                msg, view=self.CancelableTaskView(task)
            )
            if not uc.hasBeenRung:
                uc.hasBeenRung = True
                session.add(uc)
                await session.commit()
            try:
                await task
            except asyncio.CancelledError:
                pass
            await (await interaction.original_response()).edit(view=None)

    async def doRing(
        self,
        initiator: discord.Member,
        target: discord.Member,
        channel: discord.TextChannel,
    ):
        allowed_mentions = discord.AllowedMentions(users=[target])

        for _ in range(RING_COUNT):
            if target.voice:
                return  # they joined voice
            if not initiator.voice:
                return  # caller left voice

            await channel.send(
                f"HELLO, {target.mention}! {initiator.name.upper()} WANTS YOU TO JOIN {initiator.voice.channel.mention}!",
                allowed_mentions=allowed_mentions,
            )
            await asyncio.sleep(RING_DELAY)


async def setup(bot):
    await bot.add_cog(Ringing(bot))
