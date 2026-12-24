#pragma semicolon 1
#pragma newdecls required

#define SOUND_9000	"saxton_hale/9000.wav"

static bool FirstBlood;
static bool LastMann;
static bool InRegen;

void Events_PluginStart()
{
	HookEvent("arena_round_start", Events_RoundStart, EventHookMode_Pre);
	HookEvent("arena_win_panel", Events_WinPanel, EventHookMode_Pre);
	HookEvent("building_healed", Events_ObjectHealed, EventHookMode_Post);
	HookEvent("npc_hurt", Events_ObjectHurt, EventHookMode_Post);
	HookEvent("object_deflected", Events_ObjectDeflected, EventHookMode_Post);
	HookEvent("object_destroyed", Events_ObjectDestroyed, EventHookMode_Post);
	HookEvent("player_spawn", Events_PlayerSpawn, EventHookMode_Post);
	HookEvent("player_healed", Events_PlayerHealed, EventHookMode_Post);
	HookEvent("player_hurt", Events_PlayerHurt, EventHookMode_Pre);
	HookEvent("player_death", Events_PlayerDeath, EventHookMode_Post);
	HookEvent("player_team", Events_PlayerTeam, EventHookMode_Post);
	HookEvent("player_chargedeployed", Events_UberDeployed, EventHookMode_Post);
	HookEvent("post_inventory_application", Events_InventoryApplication, EventHookMode_Pre);
	HookEvent("rps_taunt_event", Events_RPSTaunt, EventHookMode_Post);
	HookEvent("teamplay_broadcast_audio", Events_BroadcastAudio, EventHookMode_Pre);
	HookEvent("teamplay_point_captured", Events_PointCaptured, EventHookMode_Post);
	HookEvent("teamplay_round_win", Events_RoundEnd, EventHookMode_Post);
	HookEvent("teamplay_setup_finished", Events_RoundStart, EventHookMode_Post);
}

void Events_MapStart()
{
	AddFileToDownloadsTable("sound/" ... SOUND_9000);
}

void Events_CheckAlivePlayers(int exclude = 0, bool alive = true, bool resetMax = false)
{
	for(int i; i < TFTeam_MAX; i++)
	{
		PlayersAlive[i] = 0;
	}
	
	bool nonTeuton[TFTeam_MAXLimit];
	bool spec = Cvar[SpecTeam].BoolValue;
	for(int i = 1; i <= MaxClients; i++)
	{
		if(i != exclude && IsClientInGame(i) && Client(i).MinionType != 2)
		{
			int team = GetClientTeam(i);
			if((spec || team > TFTeam_Spectator) && ((!alive && team > TFTeam_Spectator) || IsPlayerAlive(i)))
			{
				nonTeuton[team] = true;
				if(Client(i).MinionType)
					continue;
				
				PlayersAlive[team]++;
			}
		}
	}
	
	for(int i; i < TFTeam_MAX; i++)
	{
		if(resetMax || MaxPlayersAlive[i] < PlayersAlive[i])
			MaxPlayersAlive[i] = PlayersAlive[i];
	}
	
	Action action = Forward_OnAliveChange();
	if(action == Plugin_Stop)
		return;
	
	int team = Bosses_GetBossTeam();
	ForwardOld_OnAlivePlayersChanged(PlayersAlive[team == 3 ? 2 : 3], PlayersAlive[team == 3 ? 3 : 2]);
	if(action == Plugin_Handled)
		return;
	
	int total = TotalPlayersAlive();
	if(alive && RoundStatus == 1 && !LastMann && total == 2)
	{
		LastMann = true;

		int boss[2];
		int bossTeam[2];
		for(int client = 1; client <= MaxClients; client++)
		{
			// Get remaining bosses alive
			if(client != exclude && IsClientInGame(client) && IsPlayerAlive(client) && Client(client).IsBoss && Client(client).Cfg.GetSection("sound_lastman"))
			{
				team = GetClientTeam(client);

				if(boss[0])
				{
					if(bossTeam[0] == team)
						continue;
					
					boss[1] = client;
					bossTeam[1] = team;
					break;
				}
				
				boss[0] = client;
				bossTeam[0] = team;
			}
		}

		if(boss[1])
		{
			int count[2];
			int[] players0 = new int[MaxClients];
			int[] players1 = new int[MaxClients];

			for(int client = 1; client <= MaxClients; client++)
			{
				if(IsClientInGame(client))
				{
					if(GetClientTeam(client) == bossTeam[0])
					{
						players0[count[0]++] = client;
					}
					else
					{
						players1[count[1]++] = client;
					}
				}
			}

			Bosses_PlaySound(boss[0], players1, count[1], "sound_lastman", .volume = SNDVOL_BOSS);
			Bosses_PlaySound(boss[1], players0, count[0], "sound_lastman", .volume = SNDVOL_BOSS);
		}
		else
		{
			Bosses_PlaySoundToAll(boss[0], "sound_lastman", .volume = SNDVOL_BOSS);
		}
	}

	if(Enabled && alive)
	{
		// Kill all teutons if everyone on the team is dead
		for(int i = 1; i <= MaxClients; i++)
		{
			if(i != exclude && Client(i).MinionType == 2 && IsClientInGame(i) && IsPlayerAlive(i))
			{
				if(!nonTeuton[GetClientTeam(i)])
					ForcePlayerSuicide(i);
			}
		}
	}
	
	if(Enabled && RoundStatus == 1)
		Gamemode_CheckPointUnlock(total, !LastMann);
}

static Action Events_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	FirstBlood = true;
	LastMann = false;
	Gamemode_RoundStart();

	// Disables the siren noise
	event.BroadcastDisabled = true;
	return Plugin_Changed;
}

static void Events_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	Gamemode_RoundEnd(event.GetInt("team"));
}

static Action Events_BroadcastAudio(Event event, const char[] name, bool dontBroadcast)
{
	if(Enabled)
	{
		char sound[64];
		event.GetString("sound", sound, sizeof(sound));
		if(!StrContains(sound, "Game.Your", false) || StrEqual(sound, "Game.Stalemate", false) || !StrContains(sound, "Announcer.AM_RoundStartRandom", false))
			return Plugin_Handled;
	}
	return Plugin_Continue;
}

static Action Events_ObjectDeflected(Event event, const char[] name, bool dontBroadcast)
{
	if(!event.GetInt("weaponid"))
	{
		int victim = GetClientOfUserId(event.GetInt("ownerid"));
		if(Client(victim).IsBoss && IsPlayerAlive(victim))	// Yes, airblast can hit dead players
		{
			int attacker = GetClientOfUserId(event.GetInt("userid"));
			if(attacker)
				CustomAttrib_OnAirblastBoss(victim, attacker);
		}
	}
	return Plugin_Continue;
}

static Action Events_ObjectDestroyed(Event event, const char[] name, bool dontBroadcast)
{
	TFObjectType type = view_as<TFObjectType>(event.GetInt("objecttype"));
	if(Enabled && type == TFObject_Teleporter)
	{
		if(GetEntProp(event.GetInt("index"), Prop_Send, "m_iObjectMode") == view_as<int>(TFObjectMode_Exit))
		{
			int client = GetClientOfUserId(event.GetInt("userid"));
			if(client)
			{
				//TODO: Check for m_bIsTeleportingUsingEurekaEffect instead
				if(TF2_IsPlayerInCondition(client, TFCond_Taunting))
					TF2Tools_RemoveCondition(client, TFCond_Taunting);
			}
		}
	}
	
	int client = GetClientOfUserId(event.GetInt("attacker"));
	if(Client(client).IsBoss)
	{
		static const char classnames[][] = {"dispenser", "teleporter", "sentry", "sapper", "custom"};
		if(view_as<int>(type) >= sizeof(classnames))
			type = view_as<TFObjectType>(sizeof(classnames) - 1);
		
		if(!Bosses_PlaySoundToAll(client, "sound_kill", classnames[type], client, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS))
			Bosses_PlaySoundToAll(client, "sound_kill_buildable", _, client, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
	}
	return Plugin_Continue;
}

static void Events_ObjectHealed(Event event, const char[] name, bool dontBroadcast)
{
	int healer = event.GetInt("healer");
	if(healer > 0 && healer <= MaxClients)
	{
		Client(healer).Healing += event.GetInt("amount");
		Client(healer).RefreshAt = 0.0;
	}
}

static void Events_ObjectHurt(Event event, const char[] name, bool dontBroadcast)
{
	int victim = event.GetInt("entindex");
	if(IsValidEntity(victim))
	{
		int attacker = GetClientOfUserId(event.GetInt("attacker_player"));
		int damage = event.GetInt("damageamount");
		
		if(attacker > 0 && attacker <= MaxClients)
		{
			int health = GetEntProp(victim, Prop_Data, "m_iHealth");
			int activedamage = damage;
			if(health < 0)
			{
				activedamage += health;
				if(activedamage < 0)
					activedamage = 0;
			}
			
			Client(attacker).RefreshAt = 0.0;
			Client(attacker).TotalDamage += activedamage;
			
			int team = GetClientTeam(attacker);
			for(int i = 1; i <= MaxClients; i++)
			{
				if(attacker != i && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == team)
				{
					int entity = GetPlayerWeaponSlot(i, TFWeaponSlot_Secondary);
					if(entity != -1 &&
					   HasEntProp(entity, Prop_Send, "m_bHealing") &&
					   GetEntProp(entity, Prop_Send, "m_bHealing") &&
					   GetEntPropEnt(entity, Prop_Send, "m_hHealingTarget") == attacker)
					{
						Client(i).Assist += GetEntProp(entity, Prop_Send, "m_bChargeRelease") ? activedamage : activedamage / 2;
						Client(i).RefreshAt = 0.0;
					}
				}
			}
		}
	}
}

static void Events_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if(client && Cvar[DisguiseModels].BoolValue)
	{
		if(GetClientTeam(client) % 2)
		{
			Attrib_Remove(client, "vision opt in flags", 406);
		}
		else
		{
			Attrib_Set(client, "vision opt in flags", 406, 4.0);
		}

		SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", 0, _, 0);
		SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", 0, _, 3);
	}
	
	Events_CheckAlivePlayers();
}

static void Events_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if(client && Cvar[DisguiseModels].BoolValue)
	{
		if(event.GetInt("team") % 2)
		{
			Attrib_Remove(client, "vision opt in flags", 406);
		}
		else
		{
			Attrib_Set(client, "vision opt in flags", 406, 4.0);
		}

		SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", 0, _, 0);
		SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", 0, _, 3);
	}
	
	Events_CheckAlivePlayers();
}

static Action Events_InventoryApplication(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if(client)
	{
		if(Client(client).IsBoss)
		{
			Bosses_Equip(client);
			Weapons_ChangeMenu(client, Cvar[PreroundTime].IntValue);
		}
		else if(Enabled && !Client(client).MinionType)
		{
			// There's issues with items sometimes carrying over
			if(!InRegen)
			{
				bool found;
				int entity, i;
				while(TF2_GetItem(client, entity, i))
				{
					if(!GetEntProp(entity, Prop_Send, "m_iAccountID"))
					{
						Debug("Found Bad Weapon");
						TF2_RemoveItem(client, entity);
						found = true;
					}
				}

				/* Things such as spellbooks get detected by this
				i = 0;
				while(TF2U_GetWearable(client, entity, i))
				{
					if(!GetEntProp(entity, Prop_Send, "m_iAccountID"))
					{
						Debug("Found Bad Wearable");
						TF2Tools_RemoveWearable(client, entity);
						found = true;
					}
				}*/

				if(found)
				{
					InRegen = true;
					Debug("Regenerating");
					TF2Tools_RegeneratePlayer(client);
					InRegen = false;
					// If it finds bad weapons twice, we can assume it's some other plugin doing this
					return Plugin_Continue;
				}
			}

			// Because minion plugins don't swap em back
			SetVariantString(NULL_STRING);
			AcceptEntityInput(client, "SetCustomModelWithClassAnimations");
			
			if(RoundStatus == 0 && (Weapons_InMenu(client) || GetClientMenu(client) == MenuSource_None))
			{
				if(Client(client).NoChanges)
				{
					if(GetClientMenu(client) != MenuSource_None)
						CancelClientMenu(client);
				}
				else
				{
					Weapons_ChangeMenu(client, Cvar[PreroundTime].IntValue);
				}
			}
		}
		
		CustomAttrib_OnInventoryApplication(userid);
	}
	return Plugin_Continue;
}

static void Events_PlayerHealed(Event event, const char[] name, bool dontBroadcast)
{
	if(Cvar[RefreshDmg].BoolValue)
	{
		int client = GetClientOfUserId(event.GetInt("patient"));
		if(Client(client).IsBoss)
			Gamemode_UpdateHUD(GetClientTeam(client), true);
		
		client = GetClientOfUserId(event.GetInt("healer"));
		if(client)
			Client(client).RefreshAt = 0.0;
	}
}

static Action Events_PlayerHurt(Event event, const char[] name, bool dontBroadcast)
{
	bool changed;
	int victim = GetClientOfUserId(event.GetInt("userid"));
	if(victim > 0 && victim <= MaxClients)
	{
		int attacker = GetClientOfUserId(event.GetInt("attacker"));
		int damage = event.GetInt("damageamount");
		
		if(victim != attacker && attacker > 0 && attacker <= MaxClients)
		{
			int health = Client(victim).Health;
			int activedamage = damage;
			if(health < 0)
			{
				activedamage += health;
				if(activedamage < 0)
					activedamage = 0;
			}
			
			Client(attacker).RefreshAt = 0.0;
			Client(attacker).TotalDamage += activedamage;
			
			int team = GetClientTeam(attacker);
			for(int i = 1; i <= MaxClients; i++)
			{
				if(attacker != i && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == team)
				{
					int entity = GetPlayerWeaponSlot(i, TFWeaponSlot_Secondary);
					if(entity != -1 &&
					   HasEntProp(entity, Prop_Send, "m_bHealing") &&
					   GetEntProp(entity, Prop_Send, "m_bHealing") &&
					   GetEntPropEnt(entity, Prop_Send, "m_hHealingTarget") == attacker)
					{
						Client(i).Assist += GetEntProp(entity, Prop_Send, "m_bChargeRelease") ? activedamage : activedamage / 2;
						Client(i).RefreshAt = 0.0;
					}
				}
			}
		}
		
		if(Client(victim).IsBoss)
		{
			float ragedmg = Client(victim).RageDamage;
			if(ragedmg > 0.0)
			{
				float rage = Client(victim).GetCharge(0);
				float maxrage = Client(victim).RageMax;
				if(rage < maxrage)
				{
					float debuff = Client(victim).RageDebuff;
					if(debuff != 1.0)
						Client(victim).RageDebuff = 1.0;
					
					rage += (damage * 100.0 * debuff / ragedmg);
					if(rage > maxrage)
					{
						Bosses_PlaySoundToAll(victim, "sound_full_rage", _, victim, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
						rage = maxrage;
					}
					
					Client(victim).SetCharge(0, rage);
				}
			}
			
			if(event.GetBool("minicrit") && event.GetBool("allseecrit"))
			{
				event.SetBool("allseecrit", false);
				changed = true;
			}
			
			int team = GetClientTeam(victim);
			int health = GetClientHealth(victim);
			if(health < 1)
			{
				int maxhealth = Client(victim).MaxHealth;
				int maxlives = Client(victim).MaxLives;
				int lives = Client(victim).Lives;
				while(lives > 1)
				{
					switch(ForwardOld_OnLoseLife(victim, lives, maxlives))
					{
						case Plugin_Changed:
						{
							if(lives > maxlives)
								maxlives = lives;
						}
						case Plugin_Handled, Plugin_Stop:
						{
							return Plugin_Handled;
						}
					}
					
					Bosses_UseSlot(victim, -1, -1);
					
					lives--;
					if(Client(attacker).IsBoss)	// In Boss vs Boss, don't penerate lives
					{
						event.SetInt("damageamount", event.GetInt("damageamount")+health);
						changed = true;
						
						health = maxhealth;
					}
					else
					{
						health += maxhealth;
					}
					
					if(health > 0)
					{
						SetEntityHealth(victim, health);
						
						char buffer[64];
						
						int bosses, mercs;
						int[] boss = new int[MaxClients];
						int[] merc = new int[MaxClients];
						
						for(int i = 1; i <= MaxClients; i++)
						{
							if(IsClientInGame(i))
							{
								if(Client(i).IsBoss)
								{
									boss[bosses++] = i;
								}
								else
								{
									merc[mercs++] = i;
									
									Bosses_GetBossNameCfg(Client(victim).Cfg, buffer, sizeof(buffer), GetClientLanguage(victim));
									if(lives == 1)
									{
										ShowGameText(i, "ico_notify_flag_moving_alt", team, "%t", "Lost Life", buffer);
									}
									else
									{
										ShowGameText(i, "ico_notify_flag_moving_alt", team, "%t", "Lost Lives", buffer, lives);
									}
								}	
							}
						}
						
						IntToString(lives, buffer, sizeof(buffer));
						if(!MultiBosses())
						{
							if(!Bosses_PlaySoundToAll(victim, "sound_lifeloss", buffer, .volume = SNDVOL_BOSS))
							{
								if(lives != 1 || !Bosses_PlaySoundToAll(victim, "sound_last_life", .volume = SNDVOL_BOSS))
									Bosses_PlaySoundToAll(victim, "sound_nextlife", .volume = SNDVOL_BOSS);
							}
						}
						else if(Bosses_PlaySound(victim, merc, mercs, "sound_lifeloss", buffer, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS))
						{
							Bosses_PlaySound(victim, boss, bosses, "sound_lifeloss", buffer, victim, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
						}
						else if(lives == 1 && Bosses_PlaySound(victim, merc, mercs, "sound_last_life", _, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS))
						{
							Bosses_PlaySound(victim, boss, bosses, "sound_last_life", _, victim, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
						}
						else if(Bosses_PlaySound(victim, merc, mercs, "sound_nextlife", _, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS))
						{
							Bosses_PlaySound(victim, boss, bosses, "sound_nextlife", _, victim, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
						}
						break;
					}
				}
				
				Client(victim).Lives = lives;
				Client(victim).MaxLives = maxlives;
			}
			
			if(Cvar[RefreshDmg].BoolValue)
				Gamemode_UpdateHUD(team);
		}
	}
	return changed ? Plugin_Changed : Plugin_Continue;
}

static void Events_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	if(!Enabled || RoundStatus == 1)
	{
		int userid = event.GetInt("userid");
		int victim = GetClientOfUserId(userid);
		if(victim)
		{
			bool deadRinger = view_as<bool>(event.GetInt("death_flags") & TF_DEATHFLAG_DEADRINGER);
			if(!deadRinger)
			{
				if(Cvar[AggressiveOverlay].BoolValue)
					Client(victim).OverlayFor = 1.0;
				
				Events_CheckAlivePlayers(victim);
				CustomAttrib_PlayerDeath(victim);
				
				if(!Client(victim).IsBoss)
				{
					int entity, i;
					while(TF2_GetItem(victim, entity, i))
					{
						if(!GetEntProp(entity, Prop_Send, "m_iAccountID"))
							TF2_RemoveItem(victim, entity);
					}
					
					i = 0;
					while(TF2U_GetWearable(victim, entity, i))
					{
						if(!GetEntProp(entity, Prop_Send, "m_iAccountID"))
							TF2Tools_RemoveWearable(victim, entity);
					}
				}
			}
			
			if(Client(victim).IsBoss)
			{
				int bosses, mercs;
				int[] boss = new int[MaxClients];
				int[] merc = new int[MaxClients];
				
				for(int i = 1; i <= MaxClients; i++)
				{
					if(IsClientInGame(i))
					{
						if(deadRinger || Client(i).IsBoss)
						{
							boss[bosses++] = i;
						}
						else
						{
							merc[mercs++] = i;
						}
					}
				}
				
				if(event.GetInt("customkill") != TF_CUSTOM_TELEFRAG)
				{
					if(MultiBosses())
					{
						if(Bosses_PlaySound(victim, merc, mercs, "sound_death", _, SOUND_FROM_PLAYER, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS))
							Bosses_PlaySound(victim, boss, bosses, "sound_death", _, victim, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
					}
					else if(Bosses_PlaySound(victim, merc, mercs, "sound_death", .volume = SNDVOL_BOSS))
					{
						Bosses_PlaySound(victim, boss, bosses, "sound_death", .volume = SNDVOL_BOSS);
					}
				}
				
				if(!deadRinger)
					Gamemode_UpdateHUD(GetClientTeam(victim));
			}
			
			int alive = TotalPlayersAlive();
			
			int attacker = GetClientOfUserId(event.GetInt("attacker"));
			if(attacker)
			{
				if(Client(attacker).IsBoss && attacker != victim)
				{
					float engineTime = GetEngineTime();
					
					if(alive > 2)
					{
						if(!FirstBlood || !Bosses_PlaySoundToAll(attacker, "sound_first_blood", _, attacker, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS))
						{
							int spree = 1;
							if(Client(attacker).LastKillTime > engineTime - 5.0)
								spree += Client(attacker).KillSpree;
							
							Client(attacker).KillSpree = spree;
							if(spree != 3 || !Bosses_PlaySoundToAll(attacker, "sound_kspree", _, attacker, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS))
							{
								bool played;
								if(GetURandomInt() % 2)
								{
									TFClassType class = Client(victim).IsBoss ? TFClass_Unknown : TF2_GetPlayerClass(victim);
									if(deadRinger && TF2_IsPlayerInCondition(victim, TFCond_Disguised) && GetClientTeam(attacker) == GetEntProp(victim, Prop_Send, "m_nDisguiseTeam"))
									{
										int target = GetEntPropEnt(victim, Prop_Send, "m_hDisguiseTarget");
										if(target != -1 && target != attacker)
										{
											if(Client(target).IsBoss)
											{
												class = TFClass_Unknown;
											}
											else
											{
												class = view_as<TFClassType>(GetEntProp(victim, Prop_Send, "m_nDisguiseClass"));
											}
										}
									}
									
									char classname[16];
									TF2Tools_GetClassName(class, classname, sizeof(classname));
									
									played = Bosses_PlaySoundToAll(attacker, "sound_kill", classname, attacker, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
									if(!played)
									{
										char buffer[20];
										FormatEx(buffer, sizeof(buffer), "sound_kill_%s", classname);
										played = Bosses_PlaySoundToAll(attacker, buffer, _, attacker, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
									}
								}
								
								if(!played && !Bosses_PlaySoundToAll(attacker, "sound_kill", _, attacker, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS))
									Bosses_PlaySoundToAll(attacker, "sound_hit", _, attacker, SNDCHAN_AUTO, SNDLEVEL_AIRCRAFT, _, SNDVOL_BOSS);
							}
						}
					}
					
					Client(attacker).LastKillTime = engineTime;
					Bosses_UseSlot(attacker, 4, 4);
				}
				
				FirstBlood = false;
			}
			
			if(!deadRinger)
			{
				if(Client(victim).IsBoss)
				{
					Bosses_UseSlot(victim, 5, 5);
				}
				else if(Enabled)
				{
					int entity = MaxClients + 1;
					while((entity = FindEntityByClassname(entity, "obj_sentrygun")) != -1)
					{
						if(GetEntPropEnt(entity, Prop_Send, "m_hBuilder") == victim && !GetEntProp(entity, Prop_Send, "m_bMiniBuilding"))
						{
							FakeClientCommand(victim, "destroy 2");
							AcceptEntityInput(entity, "kill");
						}
					}

					Teuton_PlayerDeath(victim);
				}
				
				Client(victim).ResetByDeath();
			}
		}
	}
}

static void Events_PointCaptured(Event event, const char[] name, bool dontBroadcast)
{
	Dome_SetTeam(event.GetInt("team"));
}

static void Events_UberDeployed(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if(client)
		CustomAttrib_OnUberDeployed(client);
}

static Action Events_WinPanel(Event event, const char[] name, bool dontBroadcast)
{
	if(Enabled)
	{
		int team = -2;
		int[] clients = new int[MaxClients];
		int total;
		
		for(int client = 1; client <= MaxClients; client++)
		{
			if(IsClientInGame(client))
			{
				clients[total++] = client;
				
				if(Client(client).IsBoss)
				{
					int current = GetClientTeam(client);
					if(team == -2)
					{
						team = current;
					}
					else if(current != team)
					{
						team = -1;
					}
				}
			}
		}
		
		char top[3][64] = { "---", "---", "---" };
		int dmg[3];
		if(team > -1)
		{
			for(int i; i < total; i++)
			{
				if(!Client(clients[i]).IsBoss)
				{
					int damage = Client(clients[i]).TotalDamage + Client(clients[i]).TotalAssist;
					if(damage > dmg[0])
					{
						top[2] = top[1];
						dmg[2] = dmg[1];
						top[1] = top[0];
						dmg[1] = dmg[0];
						
						GetClientName(clients[i], top[0], sizeof(top[]));
						dmg[0] = damage;
					}
					else if(damage > dmg[1])
					{
						top[2] = top[1];
						dmg[2] = dmg[1];
						
						GetClientName(clients[i], top[1], sizeof(top[]));
						dmg[1] = damage;
					}
					else if(damage > dmg[2])
					{
						GetClientName(clients[i], top[2], sizeof(top[]));
						dmg[2] = damage;
					}
				}
			}
		}

		int color[4];
		
		char screen[256];
		for(int i; i < total; i++)
		{
			screen[0] = 0;
			SetGlobalTransTarget(clients[i]);

			if(team == -1 || !Client(clients[i]).IsBoss)
				FPrintToChat(clients[i], "%t", "You Dealt Damage", Client(clients[i]).TotalDamage, Client(clients[i]).TotalHealing, Client(clients[i]).TotalAssist);

			if(!Client(clients[i]).NoHud)
			{
				if(dmg[0] > 9000)
					ClientCommand(clients[i], "playgamesound " ... SOUND_9000);
				
				if(team == -1 || !Client(clients[i]).IsBoss)
					Format(screen, sizeof(screen), "%t", "You Dealt Damage Hud", Client(clients[i]).TotalDamage, Client(clients[i]).TotalHealing, Client(clients[i]).TotalAssist);

				if(team > -1)
					Format(screen, sizeof(screen), "%s\n \n%t", screen, "Top Damage Hud", top[0], dmg[0], top[1], dmg[1], top[2], dmg[2]);

				if(screen[0])
				{
					TF2Tools_GetTeamColor4(GetClientTeam(clients[i]), color);
					SetHudTextParamsEx(-1.0, 0.5, 15.0, {255, 255, 255, 255}, color, Cvar[BonusroundTime].FloatValue < 14.0 ? 0 : 2, 3.0);
					ShowSyncHudText(clients[i], TeamSyncHud[3], "%s", screen);
				}
			}
		}
		
		if(team > -1)
			event.BroadcastDisabled = true;
		
		int score = event.GetInt("blue_score_prev");
		if(score > event.GetInt("blue_score"))
			event.SetInt("blue_score", score);
		
		score = event.GetInt("red_score_prev");
		if(score > event.GetInt("red_score"))
			event.SetInt("red_score", score);
		
		return Plugin_Changed;
	}
	return Plugin_Continue;
}

static void Events_RPSTaunt(Event event, const char[] name, bool dontBroadcast)
{
	int victim = event.GetInt("loser");
	if(Client(victim).IsBoss)
	{
		int attacker = event.GetInt("winner");
		if(GetClientTeam(victim) != GetClientTeam(attacker))
			Client(victim).RPSHit = attacker;
	}
	else if(Client(victim).Queue > 0)
	{
		int attacker = event.GetInt("winner");
		if(GetClientTeam(victim) == GetClientTeam(attacker) && (!Preference_IsInParty(victim) || Preference_IsInParty(victim) != Preference_IsInParty(attacker)))
		{
			int queue = 5;
			if(Client(victim).Queue < queue)
				queue = Client(victim).Queue;
			
			Client(victim).Queue -= queue;
			Client(attacker).Queue += queue;

			FPrintToChat(attacker, "%t", "RPS Queue Win", queue, victim);
			FPrintToChat(victim, "%t", "RPS Queue Lost", queue, attacker);
		}
	}
}
