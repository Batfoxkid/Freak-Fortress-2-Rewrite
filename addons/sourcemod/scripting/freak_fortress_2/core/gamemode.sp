#pragma semicolon 1
#pragma newdecls required

static int MapRaids;
static bool Waiting;
static float HealingFor;
static int WinnerOverride;
static int PointUnlock;
static int MercTeam = TFTeam_Red;
static Handle BackupTimer;
static Handle HudTimer[TFTeam_MAXLimit];
static bool HasBoss[TFTeam_MAXLimit];

void Gamemode_PluginStart()
{
	for(int i; i < TFTeam_MAX; i++)
	{
		TeamSyncHud[i] = CreateHudSynchronizer();
	}
}

void Gamemode_PluginEnd()
{
	if(Enabled && TF2Tools_Loaded() && SDK_WaitingForPlayers() && FindEntityByClassname(-1, "tf_gamerules") != -1 && GameRules_GetProp("m_bInWaitingForPlayers", 1))
	{
		ServerCommand("mp_waitingforplayers_cancel 1");
		TF2_OnWaitingForPlayersEnd();
	}
}

void Gamemode_MapInit()
{
	char mapname[64];
	GetCurrentMap(mapname, sizeof(mapname));
	GetMapDisplayName(mapname, mapname, sizeof(mapname));
	if(Configs_MapIsGamemode(mapname))
	{
		bool addMaster;
		char buffer[64];
		char pointName[64] = "_vsh_cpoint";

		int length = EntityLump.Length();
		for(int i; i < length; i++)
		{
			EntityLumpEntry entry = EntityLump.Get(i);
			
			int classname = entry.FindKey("classname");
			if(classname != -1)
			{
				int index = entry.FindKey("vscripts");
				if(index != -1)
				{
					entry.Get(index, _, _, buffer, sizeof(buffer));
					if(StrEqual(buffer, "vsh/vsh.nut", false) || StrEqual(buffer, "vssaxtonhale/vsh.nut", false))
					{
						entry.Update(index, NULL_STRING, "");

						entry.Update(classname, NULL_STRING, "tf_logic_arena");

						entry.Append("OnArenaRoundStart", "vsh_setup*,Open,,0,-1");
						entry.Append("OnArenaRoundStart", "vsh_setup*,Trigger,,0,-1");
						entry.Append("OnCapEnabled", "_vsh_cmaster,FireUser1,,0,-1");

						addMaster = true;
					}
				}
				
				entry.Get(classname, _, _, buffer, sizeof(buffer));
				if(StrEqual(buffer, "team_control_point", false))
				{
					index = entry.FindKey("targetname");
					if(index == -1)
					{
						entry.Append("targetname", pointName);
					}
					else
					{
						entry.Get(index, _, _, pointName, sizeof(pointName));
					}
				}
			}

			delete entry;
		}

		if(addMaster)
		{
			EntityLumpEntry entry = EntityLump.Get(EntityLump.Append());

			entry.Append("classname", "team_control_point_master");
			entry.Append("targetname", "_vsh_cmaster");
			entry.Append("custom_position_x", "-1");
			entry.Append("custom_position_y", "-1");

			FormatEx(buffer, sizeof(buffer), "%s,SetLocked,0,0,-1", pointName);
			entry.Append("OnUser1", buffer);

			FormatEx(buffer, sizeof(buffer), "%s,ShowModel,0,0,-1", pointName);
			entry.Append("OnUser1", buffer);

			delete entry;
		}
	}
}

void Gamemode_MapStart()
{
	MapRaids = 0;
	RoundStatus = -1;
	Waiting = GameRules_GetRoundState() < RoundState_StartGame;
	PrecacheScriptSound("Announcer.AM_CapEnabledRandom");
}

void Gamemode_MapEnd()
{
	delete BackupTimer;
}

void Gamemode_RoundSetup()
{
	HealingFor = 0.0;
	RoundStatus = 0;
	WinnerOverride = -1;
	
	Gamemode_RoundReset();
	
	if(Enabled)
	{
		if(Waiting)
		{
			if(SDK_WaitingForPlayers())
			{
				Cvar[Tournament].BoolValue = true;
				ServerCommand("mp_waitingforplayers_restart 1");
			}
			else
			{
				Waiting = false;
			}
		}
		else if(!GameRules_GetProp("m_bInWaitingForPlayers", 1))
		{
			MercTeam = TFTeam_Red;

			Dome_RoundSetup();
			Goomba_RoundSetup();
			
			float preround = Cvar[PreroundTime].FloatValue;
			CreateTimer(preround / 2.857143, Gamemode_IntroTimer, _, TIMER_FLAG_NO_MAPCHANGE);
			CreateTimer(preround - 0.1, Gamemode_SetControlPoint, _, TIMER_FLAG_NO_MAPCHANGE);
			
			// Boss vs Boss
			int bosses = Cvar[BossVsBoss].IntValue;
			if(bosses > 0)
			{
				int count;
				int[] players = new int[MaxClients];
				for(int client = 1; client <= MaxClients; client++)
				{
					if(IsClientInGame(client) && GetClientTeam(client) > TFTeam_Spectator)
						players[count++] = client;
				}
					
				if(count)
				{
					SortIntegers(players, count, Sort_Random);
					
					int maxTeams = TFTeam_Red + Configs_TeamCount();
					int team = TFTeam_Red + (GetTime() % Configs_TeamCount());
					for(int i; i < count; i++)
					{
						SetEntProp(players[i], Prop_Send, "m_lifeState", 2);
						ChangeClientTeam(players[i], team);
						TF2Tools_RespawnPlayer(players[i]);
						
						team++;
						if(team >= maxTeams)
							team = TFTeam_Red;
					}
					
					for(team = maxTeams - 1; team >= TFTeam_Red; team--)
					{
						count = Preference_GetBossQueue(players, MaxClients, 0, team);
						for(int i; i < bosses && i < count; i++)
						{
							if(!Client(players[i]).IsBoss)
							{
								Bosses_CreateFromSpecial(players[i], Preference_PickBoss(players[i], team), team);
								Client(players[i]).Queue = 0;
							}
						}
					}
				}

				return;
			}
			
			// Raid FF2
			if(GetURandomFloat() < Cvar[RaidChance].FloatValue)
			{
				int limit = Cvar[RaidLimit].IntValue;
				if(limit < 1 || MapRaids < limit)
				{
					int special = Preference_PickBoss(0, _, true);

					int[] boss = new int[MaxClients];
					int amount = Preference_GetBossQueue(boss, MaxClients, 2);
					if(amount && amount >= Cvar[RaidPlayers].IntValue)
					{
						for(int i; i < amount; i++)
						{
							if(Preference_DisabledBoss(boss[i], Charset))
								continue;
							
							if(!Preference_CanAccessBoss(boss[i], special, PREF_ENABLED|PREF_PLAYING|PREF_RAID))
								continue;
							
							if(!Preference_HasWhitelisted(boss[i], special) && Preference_CanAccessBoss(boss[i], special, PREF_ENABLED|PREF_MENU|PREF_RAID))
								continue;
							
							ConfigMap cfg = Bosses_GetConfig(special);
							if(cfg)
							{
								int team;
								cfg.GetInt("bossteam", team);

								if(team == TFTeam_Spectator)
								{
									team = TFTeam_Red + (GetTime() % Configs_TeamCount());
								}
								else if(team < TFTeam_Spectator || team >= (Configs_TeamCount() + 2))
								{
									team = Cvar[BossTeam].IntValue;
								}
								
								Bosses_CreateFromSpecial(boss[i], special, team);
								Client(boss[i]).Queue = 0;
								
								int count;
								int[] players = new int[MaxClients];
								for(int client = 1; client <= MaxClients; client++)
								{
									if(!Client(client).IsBoss && IsClientInGame(client) && GetClientTeam(client) > TFTeam_Spectator)
										players[count++] = client;
								}
								
								MercTeam = TFTeam_Red + (GetTime() % (Configs_TeamCount() - 1));
								if(MercTeam >= team)
									MercTeam++;
								
								for(int b; b < count; b++)
								{
									SetEntProp(players[b], Prop_Send, "m_lifeState", 2);
									ChangeClientTeam(players[b], MercTeam);
									TF2Tools_RespawnPlayer(players[b]);
								}

								MapRaids++;
								return;
							}

							break;
						}
					}
				}
			}

			// Standard FF2
			int boss[1];
			if(Preference_GetBossQueue(boss, 1, 0))
			{
				int team;
				int special = Preference_PickBoss(boss[0]);
				ConfigMap cfg;
				if((cfg = Bosses_GetConfig(special)))
				{
					cfg.GetInt("bossteam", team);

					if(team == TFTeam_Spectator)
					{
						team = TFTeam_Red + (GetTime() % Configs_TeamCount());
					}
					else if(team < TFTeam_Spectator || team >= (Configs_TeamCount() + 2))
					{
						team = Cvar[BossTeam].IntValue;
					}
					
					Bosses_CreateFromSpecial(boss[0], special, team);
					Client(boss[0]).Queue = 0;
				}
				else
				{
					char buffer[64];
					Bosses_GetCharsetName(Charset, buffer, sizeof(buffer));
					LogError("[!!!] Failed to find a valid boss in %s (#%d)", buffer, Charset);
				}
				
				int count;
				int[] players = new int[MaxClients];
				for(int client = 1; client <= MaxClients; client++)
				{
					if(!Client(client).IsBoss && IsClientInGame(client) && GetClientTeam(client) > TFTeam_Spectator)
						players[count++] = client;
				}
				
				MercTeam = TFTeam_Red + (GetTime() % (Configs_TeamCount() - 1));
				if(MercTeam >= team)
					MercTeam++;
				
				for(int i; i < count; i++)
				{
					SetEntProp(players[i], Prop_Send, "m_lifeState", 2);
					ChangeClientTeam(players[i], MercTeam);
					TF2Tools_RespawnPlayer(players[i]);
				}

				return;
			}
			
			// No boss, normal Arena time
			int count;
			int[] players = new int[MaxClients];
			for(int client = 1; client <= MaxClients; client++)
			{
				if(IsClientInGame(client) && GetClientTeam(client) > TFTeam_Spectator)
					players[count++] = client;
			}
			
			if(count)
			{
				SortIntegers(players, count, Sort_Random);
				
				int team = TFTeam_Red + (GetTime() % Configs_TeamCount());
				for(int i; i < count; i++)
				{
					SetEntProp(players[i], Prop_Send, "m_lifeState", 2);
					ChangeClientTeam(players[i], team);
					TF2Tools_RespawnPlayer(players[i]);
					
					team++;
					if(team >= (TFTeam_Red + Configs_TeamCount()))
						team = TFTeam_Red;
				}
			}
		}
	}
}

public void TF2_OnWaitingForPlayersStart()
{
	if(Enabled && SDK_WaitingForPlayers() && GameRules_GetProp("m_bInWaitingForPlayers", 1))	// Yes, m_bInWaitingForPlayers is needed here
	{
		Waiting = false;
		Cvar[Tournament].BoolValue = false;
		Cvar[MovementFreeze].BoolValue = false;
		CreateTimer(4.0, Gamemode_TimerRespawn, _, TIMER_FLAG_NO_MAPCHANGE|TIMER_REPEAT);

		delete BackupTimer;
		BackupTimer = CreateTimer(Cvar[WaitingTime].FloatValue + 5.0, Gamemode_BackupWaiting);

		if(SDK_FireEntityOutput() && GameRules_GetProp("m_nGameType") == 4)
		{
			int iArenaLogic = FindEntityByClassname(MaxClients + 1, "tf_logic_arena");

			if (iArenaLogic != -1)
			{
				FireEntityOutput(iArenaLogic, "OnArenaRoundStart", iArenaLogic);
				FireEvent(CreateEvent("arena_round_start"));
			}
		}
	}
}

public void TF2_OnWaitingForPlayersEnd()
{
	if(Enabled && SDK_WaitingForPlayers())
		Cvar[MovementFreeze].BoolValue = true;
}

static Action Gamemode_TimerRespawn(Handle timer)
{
	if(!GameRules_GetProp("m_bInWaitingForPlayers", 1))
		return Plugin_Stop;

	GameRules_SetProp("m_bInWaitingForPlayers", false, 1);
	for(int client = 1; client <= MaxClients; client++)
	{
		if(IsClientInGame(client) && !IsPlayerAlive(client) && GetClientTeam(client) > 1 && GetEntProp(client, Prop_Send, "m_iDesiredPlayerClass"))
			TF2Tools_RespawnPlayer(client);
	}
	GameRules_SetProp("m_bInWaitingForPlayers", true, 1);
	return Plugin_Continue;
}

static Action Gamemode_BackupWaiting(Handle timer)
{
	// There is some cases where waiting for players could get stuck and fail to restart the round
	// Here's the duct tape fix until I can find a way to properly patch it
	if(GameRules_GetProp("m_bInWaitingForPlayers", 1))
	{
		ServerCommand("mp_waitingforplayers_cancel 1");
		TF2_OnWaitingForPlayersEnd();
	}
	
	BackupTimer = null;
	return Plugin_Continue;
}

static Action Gamemode_IntroTimer(Handle timer)
{
	for(int client = 1; client <= MaxClients; client++)
	{
		if(IsClientInGame(client))
		{
			if(!Client(client).IsBoss || !ForwardOld_OnMusicPerBoss(client) || (!Bosses_PlaySoundToClient(client, client, "sound_intro", .volume = SNDVOL_BOSS) && !Bosses_PlaySoundToClient(client, client, "sound_begin", .volume = SNDVOL_BOSS)))
			{
				int team = GetClientTeam(client);
				int i;
				for(; i < MaxClients; i++)
				{
					int boss = FindClientOfBossIndex(i);
					if(boss != -1 && GetClientTeam(boss) != team && (Bosses_PlaySoundToClient(boss, client, "sound_intro", .volume = SNDVOL_BOSS) || Bosses_PlaySoundToClient(boss, client, "sound_begin", .volume = SNDVOL_BOSS)))
						break;
				}
				
				if(i == MaxClients)
				{
					int boss = FindClientOfBossIndex(0);
					if(boss != -1)
					{
						if(!Bosses_PlaySoundToClient(boss, client, "sound_intro", .volume = SNDVOL_BOSS))
							Bosses_PlaySoundToClient(boss, client, "sound_begin", .volume = SNDVOL_BOSS);
					}
				}
			}
		}
	}
	return Plugin_Continue;
}

static Action Gamemode_SetControlPoint(Handle timer)
{
	Events_CheckAlivePlayers();
	
	PointUnlock = 0;
	int players = TotalPlayersAlive();
	
	float time;
	bool found;
	for(int i; i < MaxClients; i++)
	{
		int client = FindClientOfBossIndex(i);
		if(client != -1)
		{
			if(Client(client).Cfg.GetFloat("pointtime", time))
			{
				found = true;
				
				float delay;
				if(Client(client).Cfg.GetFloat("pointdelay", delay))
					time = (players * delay) + time;
			}
			
			if(Client(client).Cfg.GetInt("pointalive", PointUnlock))
				found = true;
				
			if(found)
				break;
		}
	}
		
	if(!found)
	{
		char buffer[256];
		Cvar[CaptureTime].GetString(buffer, sizeof(buffer));
		time = ParseExpr(buffer, Formula_BasicValue, float(players));
		
		Cvar[CaptureAlive].GetString(buffer, sizeof(buffer));
		PointUnlock = RoundToCeil(ParseExpr(buffer, Formula_BasicValue, float(players)));
	}
	
	if(time > 0.001)
	{
		SetArenaCapEnableTime(time);
	}
	else if(time > -0.001)
	{
		SetArenaCapEnableTime(0.0);
		SetControlPoint(false);
	}
	return Plugin_Continue;
}

void Gamemode_RoundStart()
{
	// Rare map instances of round start being called multiple times
	if(RoundStatus == 1)
		return;
	
	if(!GameRules_GetProp("m_bInWaitingForPlayers", 1))
	{
		RoundStatus = 1;

		Events_CheckAlivePlayers(_, _, true);

		ArrayList teams = new ArrayList();
		int[] merc = new int[MaxClients];
		int[] boss = new int[MaxClients];
		int mercs, bosses;

		bool bvb = Cvar[BossVsBoss].BoolValue;
		bool specTeam = Cvar[SpecTeam].BoolValue;
		for(int client = 1; client <= MaxClients; client++)
		{
			if(IsClientInGame(client))
			{
				int team = GetClientTeam(client);
				if((specTeam || team > TFTeam_Spectator) && teams.FindValue(team) == -1)
					teams.Push(team);

				if(Client(client).IsBoss)
				{
					boss[bosses++] = client;
				}
				else
				{
					merc[mercs++] = client;
					
					if(Enabled && IsPlayerAlive(client))
					{
						if(!bvb && IsFakeClient(client) && team != MercTeam)
						{
							SetEntProp(client, Prop_Send, "m_lifeState", 2);
							ChangeClientTeam(client, MercTeam);
							TF2Tools_RespawnPlayer(client);
						}
						else
						{
							TF2Tools_RegeneratePlayer(client);
						}

						RequestFrame(PostRoundStart, GetClientUserId(client));
					}
				}
			}
		}

		Teuton_RoundStart(bvb ? 0 : MercTeam);
		
		char buffer[512];
		bool displayRank = Cvar[RankingStyle].IntValue > 1;
		int teamCount = teams.Length;
		float multi;
		for(int i; i < bosses; i++)
		{
			int team = GetClientTeam(boss[i]);
			int amount = 1;
			for(int a = specTeam ? TFTeam_Unassigned : TFTeam_Spectator; a < TFTeam_MAX; a++)
			{
				if(team != a)
					amount += PlayersAlive[a];
			}
			
			// Divide health with number of teams in BvB
			if(bvb && teamCount > 2)
				amount /= teamCount - 1;
			
			Bosses_SetHealth(boss[i], amount);
			
			if(Client(boss[i]).Cfg.Get("command", buffer, sizeof(buffer)))
				ServerCommand(buffer);
			
			Forward_OnBossCreated(boss[i], Client(boss[i]).Cfg, false);

			bool value;
			if(!Client(boss[i]).Cfg.GetBool("nomods", value, false) || !value)
				Preference_ApplyDifficulty(boss[i], boss[i], false);
			
			int rank = Ranking_ApplyEffects(boss[i], multi);
			
			int maxhealth = Client(boss[i]).MaxHealth;
			int maxlives = Client(boss[i]).MaxLives;
			
			for(int a; a < mercs; a++)
			{
				Bosses_GetBossNameCfg(Client(boss[i]).Cfg, buffer, sizeof(buffer), GetClientLanguage(merc[a]));
				SetGlobalTransTarget(merc[a]);
				
				if(maxlives > 1)
				{
					Format(buffer, sizeof(buffer), "%t", "Boss Spawned As Lives", boss[i], buffer, maxhealth, maxlives);
				}
				else
				{
					Format(buffer, sizeof(buffer), "%t", "Boss Spawned As", boss[i], buffer, maxhealth);
				}

				if(displayRank && rank)
				{
					Format(buffer, sizeof(buffer), "%s %t", buffer, "As Rank", rank);

					if(multi != 1.0)
						Format(buffer, sizeof(buffer), "%s %t", buffer, "Rank Debuff", RoundFloat((multi - 1.0) * 100.0));
				}

				FPrintToChatEx(merc[a], boss[i], buffer);
				if(bosses == 1)
					ShowGameText(merc[a], _, 0, buffer);
			}
		}

		delete teams;
		
		Music_RoundStart();
	}
}

static void PostRoundStart(int userid)
{
	int client = GetClientOfUserId(userid);
	if(client && IsPlayerAlive(client) && !Client(client).IsBoss && !Client(client).MinionType)
	{
		TF2_RefillMaxAmmo(client);

		int entity = GetPlayerWeaponSlot(client, TFWeaponSlot_Secondary);
		if(IsValidEntity(entity) && HasEntProp(entity, Prop_Send, "m_flChargeLevel"))
			SetEntPropFloat(entity, Prop_Send, "m_flChargeLevel", Attrib_FindOnPlayer(client, "ubercharge_preserved_on_spawn_max", 811));
	}
}

void Gamemode_CheckPointUnlock(int alive, bool notice)
{
	if(PointUnlock > 0 && alive <= PointUnlock)
	{
		if(notice && !GetControlPoint())
		{
			EmitGameSoundToAll("Announcer.AM_CapEnabledRandom");
			for(int client = 1; client <= MaxClients; client++)
			{
				if(IsClientInGame(client) && IsPlayerAlive(client))
					ShowGameText(client, "ico_notify_flag_moving_alt", _, "%t", "Point Unlocked");
			}
		}
		
		GameRules_SetPropFloat("m_flCapturePointEnableTime", GetGameTime());
		SetControlPoint(true);
		PointUnlock = 0;
	}
}

void Gamemode_OverrideWinner(int team = -1)
{
	WinnerOverride = team;
}

void Gamemode_RoundEnd(int winteam)
{
	RoundStatus = 2;
	
	// If we overriden the winner, such as spec teams
	int winner = WinnerOverride == -1 ? winteam : WinnerOverride;
	
	int[] clients = new int[MaxClients];
	int[] teams = new int[MaxClients];
	int total;
	
	bool overlay = Cvar[AggressiveOverlay].BoolValue;
	for(int client = 1; client <= MaxClients; client++)
	{
		if(IsClientInGame(client))
		{
			teams[total] = GetClientTeam(client);
			clients[total++] = client;
			if(overlay)
				Client(client).OverlayFor = 1.0;
		}
	}
	
	Music_RoundEnd(clients, total, winner);

	if(Enabled)
		Ranking_RoundEnd(clients, total, winner);
	
	/*
		Welcome to overly complicated land:
		
		Center Huds:
			Checks for "group" to find team name for that team lowest boss index takes prio
			Gathers health and max health of that team
			Saves lastBoss[] in case of solo boss
		
		Sounds:
			Gets the lowest boss index of each team that have sound_win (if they won) or sound_fail (if they lost and alive)
			Other bosses play sound_win on themself if they also won
			Other bosses play sound_fail on themself if the global sound wasn't a sound_win, they lost, and alive or if no there was no global sound
		
			I hear my win sound			- My team won, I have a sound_win, Lowest boss index of my team
			I hear my lose sound		- My team lost, I have a sound_fail, Winners don't have a sound_win, I'm alive or there wasn't a global lose sound
			I hear other's win sound	- My team lost or my team won but I don't have sound_win
			I hear other's lose sound	- Winners don't have a sound_win, My team won or don't have a sound_fail or I'm dead and there was a global lose sound
			I hear nothing				- No winners have sound_win and no losers have sound_fail
	*/
	
	char buffer[64];
	int bosses[TFTeam_MAXLimit], totalHealth[TFTeam_MAXLimit], totalMax[TFTeam_MAXLimit], lastBoss[TFTeam_MAXLimit], lowestBoss[TFTeam_MAXLimit], lowestIndex[TFTeam_MAXLimit], teamName[TFTeam_MAXLimit], teamIndex[TFTeam_MAXLimit];
	for(int i; i < total; i++)
	{
		if(Client(clients[i]).IsBoss)
		{
			bosses[teams[i]]++;					// If it's a team or a single boss
			lastBoss[teams[i]] = clients[i];	// For single boss health left HUD
			
			bool alive = IsPlayerAlive(clients[i]);
			int index = Client(clients[i]).Index;
			
			// Find the best boss to play their sound
			if(!lowestBoss[teams[i]] || index < lowestIndex[teams[i]])
			{
				bool found = (alive || winner == teams[i]);
				if(found)
					found = Client(clients[i]).Cfg.GetSection(winner == teams[i] ? "sound_win" : "sound_fail") != null;
				
				if(found)
				{
					lowestBoss[teams[i]] = clients[i];
					lowestIndex[teams[i]] = index;
				}
			}
			
			int maxhealth = Client(clients[i]).MaxHealth * Client(clients[i]).MaxLives;
			totalMax[teams[i]] += maxhealth;
			
			// Show chat message version
			if(alive && !Client(clients[i]).MinionType)
			{
				int health = Client(clients[i]).Health;
				if(health > 0)
				{
					totalHealth[teams[i]] += health;
				}
				else
				{
					health = 0;
				}
				
				for(int a; a < total; a++)
				{
					if(health || !Client(clients[a]).IsBoss)
					{
						Bosses_GetBossNameCfg(Client(clients[i]).Cfg, buffer, sizeof(buffer), GetClientLanguage(clients[a]));
						FPrintToChatEx(clients[a], clients[i], "%t", "Boss Had Health Left", buffer, clients[i], health, maxhealth);
					}
				}
			}
			
			// Use a team name if a boss has one
			if(!teamName[teams[i]] || index < teamIndex[teams[i]])
			{
				if(Client(clients[i]).Cfg.GetSize("group"))
				{
					teamName[teams[i]] = clients[i];
					teamIndex[teams[i]] = index;
				}
			}
			
			// Move em back from spec team
			if(teams[i] <= TFTeam_Spectator)
				SDKCall_ChangeClientTeam(clients[i], teams[i] + 2);
		}
	}
	
	bool spec = Cvar[SpecTeam].BoolValue;

	int color[4];
	TF2Tools_GetTeamColor4(winner, color);

	char screen[256];
	for(int a; a < total; a++)
	{
		strcopy(screen, sizeof(screen), " ");
		
		if(!Client(clients[a]).NoHud)
		{
			float pos = 0.5 - (Configs_TeamCount() * 0.05);
			SetGlobalTransTarget(clients[a]);

			for(int i; i < TFTeam_MAX; i++)
			{
				if(HasBoss[i] && bosses[i])
				{
					pos -= 0.05;
					
					if(teamName[i])	// Team with a Name
					{
						Bosses_GetBossNameCfg(Client(teamName[i]).Cfg, buffer, sizeof(buffer), GetClientLanguage(clients[a]), "group");
						Format(screen, sizeof(screen), "%s\n%t", screen, "Team Had Health Left Hud", "_s", buffer, totalHealth[i], totalMax[i]);
					}
					else if(bosses[i] == 1)	// Solo Boss
					{
						Bosses_GetBossNameCfg(Client(lastBoss[i]).Cfg, buffer, sizeof(buffer), GetClientLanguage(clients[a]));
						Format(screen, sizeof(screen), "%s\n%t", screen, "Boss Had Health Left Hud", buffer, lastBoss[i], totalHealth[i], totalMax[i]);
					}
					else	// Team without a Name
					{
						FormatEx(buffer, sizeof(buffer), "Team %d", i);
						Format(screen, sizeof(screen), "%s\n%t", screen, "Team Had Health Left Hud", buffer, totalHealth[i], totalMax[i]);
					}
				}
				else if(Enabled && MaxPlayersAlive[i] && (spec || i > TFTeam_Spectator))
				{
					pos -= 0.05;
					
					FormatEx(buffer, sizeof(buffer), "Team %d", i);
					Format(screen, sizeof(screen), "%s\n%t", screen, "Team Had Players Left Hud", buffer, PlayersAlive[i], MaxPlayersAlive[i]);
				}

				if(i != 2 && i != 3 && HasBoss[i])
					ClearSyncHud(clients[a], TeamSyncHud[i]);
			}

			int bytes = strlen(screen);
			if(bytes > 2)
			{
				SetHudTextParamsEx(-1.0, pos, 15.0, {255, 255, 255, 255}, color, Cvar[BonusroundTime].FloatValue < 12.0 ? 0 : 2, 15.0 / float(bytes));
				ShowSyncHudText(clients[a], TeamSyncHud[2], screen);
			}
		}
	}

	for(int i; i < TFTeam_MAX; i++)
	{
		HasBoss[i] = false;
		delete HudTimer[i];
	}
	
	// Figure out which boss we should play
	int globalBoss, globalTeam;
	if(lowestBoss[winner])
	{
		globalBoss = lowestBoss[winner];
		globalTeam = winner;
	}
	else
	{
		int index = 99;
		for(int i; i < TFTeam_MAX; i++)
		{
			if(lowestBoss[i] && lowestIndex[i] < index)
			{
				index = lowestIndex[i];
				globalBoss = lowestBoss[i];
				globalTeam = i;
			}
		}
	}
	
	if(total)
	{
		// Gather who hears global and play locals
		int globalCount;
		int[] globalSound = new int[total];
		for(int i; i < total; i++)
		{
			if(clients[i] != globalBoss && Client(clients[i]).IsBoss)
			{
				if(winner == teams[i])
				{
					// Play sound_win for themself if they are on the winning team
					if(Bosses_PlaySoundToClient(clients[i], clients[i], "sound_win", .volume = SNDVOL_BOSS))
						continue;
				}
				else if(globalTeam != winner)
				{
					// Play sound_fail for themself if: Global sound wasn't a sound_win, Global sound didn't exist or they're alive
					if(!globalBoss || IsPlayerAlive(clients[i]))
					{
						if(Bosses_PlaySoundToClient(clients[i], clients[i], "sound_fail", .volume = SNDVOL_BOSS))
							continue;
					}
				}
			}
			
			globalSound[globalCount++] = clients[i];
		}
		
		// Play global sound
		if(globalBoss)
			Bosses_PlaySound(globalBoss, globalSound, globalCount, globalTeam == winner ? "sound_win" : "sound_fail", .volume = SNDVOL_BOSS);
	}
	
	// Give Queue Points
	if(Enabled && total)
	{
		int[] points = new int[MaxClients+1];
		for(int i; i < total; i++)
		{
			points[clients[i]] = (Client(clients[i]).IsBoss || (GetClientTeam(clients[i]) <= TFTeam_Spectator && !IsPlayerAlive(clients[i]))) ? 0 : 10;
		}
		
		if(ForwardOld_OnAddQueuePoints(points, MaxClients+1))
		{
			for(int i; i < total; i++)
			{
				Client(clients[i]).Queue += points[clients[i]];
			}
		}
	}
}

void Gamemode_RoundReset()
{
	for(int client = 1; client <= MaxClients; client++)
	{
		if(IsClientInGame(client))
		{
			Client(client).ResetByRound();
			if(GetClientTeam(client) > TFTeam_Spectator)
				Bosses_Remove(client);
			
			for(int i; i < TFTeam_MAX; i++)
			{
				ClearSyncHud(client, TeamSyncHud[i]);
			}
		}
	}
}

int Gamemode_MercTeam()
{
	return MercTeam;
}

void Gamemode_UpdateHUD(int team, bool healing = false, bool nobar = false)
{
	if(!Enabled || RoundStatus == 1)
	{
		int setting = Cvar[HealthBar].IntValue;
		if(setting)
		{
			int lastCount, count;
			if(HasBoss[team])
			{
				for(int i; i < TFTeam_MAX; i++)
				{
					if(HasBoss[i])
						count++;
				}
				
				lastCount = count;
			}
			else
			{
				count++;
				HasBoss[team] = true;
				for(int i; i < TFTeam_MAX; i++)
				{
					if(i != team && HasBoss[i])
					{
						count++;
						lastCount++;
						Gamemode_UpdateHUD(i, healing, true);
					}
				}
			}
			
			int[] clients = new int[MaxClients];
			int total;
			
			for(int client = 1; client <= MaxClients; client++)
			{
				if(IsClientInGame(client))
					clients[total++] = client;
			}
			
			int health, lives, maxhealth, maxcombined, combined, bosses;
			for(int i; i < total; i++)
			{
				if(Client(clients[i]).IsBoss && GetClientTeam(clients[i]) == team)
				{
					if(IsPlayerAlive(clients[i]))
					{
						bosses++;
						int hp = GetClientHealth(clients[i]);
						if(hp > 0)
						{
							health += hp;
							lives += Client(clients[i]).Lives;
							combined += Client(clients[i]).Health;
						}
					}
					
					int maxhp = SDKCall_GetMaxHealth(clients[i]);
					maxhealth += maxhp;
					maxcombined += maxhp + (Client(clients[i]).MaxHealth * (Client(clients[i]).MaxLives - 1));
				}
			}
			
			if(setting > 1 && maxcombined)
			{
				if(count > 1)
				{
					int color[4];
					TF2Tools_GetTeamColor4(team, color);

					float x = (team % 2) ? 0.43 : 0.53;
					float y = 0.12 + ((team / 2) * 0.05);
					for(int i; i < total; i++)
					{
						if(Client(clients[i]).NoHud || (GetClientButtons(clients[i]) & IN_SCORE))
							continue;
						
						if(IsPlayerAlive(clients[i]))
						{
							SetHudTextParamsEx(x, y, 3.0, color, color, 0, 0.35, 0.0, 0.1);
						}
						else
						{
							SetHudTextParamsEx(x, y+0.1, 3.0, color, color, 0, 0.35, 0.0, 0.1);
						}
						
						if(bosses > 1)
						{
							ShowSyncHudText(clients[i], TeamSyncHud[team], "%d", combined);
						}
						else if(lives > 1)
						{
							ShowSyncHudText(clients[i], TeamSyncHud[team], "%d (x%d)", health, lives);
						}
						else
						{
							ShowSyncHudText(clients[i], TeamSyncHud[team], "%d", health);
						}
					}
				}
				else
				{
					for(int i; i < total; i++)
					{
						if(Client(clients[i]).NoHud || (GetClientButtons(clients[i]) & IN_SCORE))
							continue;
						
						if(IsPlayerAlive(clients[i]))
						{
							SetHudTextParams(-1.0, 0.12, 3.0, 200, 255, 200, 255, 0, 0.35, 0.0, 0.1);
						}
						else
						{
							SetHudTextParams(-1.0, 0.22, 3.0, 200, 255, 200, 255, 0, 0.35, 0.0, 0.1);
						}
						
						if(bosses > 1)
						{
							ShowSyncHudText(clients[i], TeamSyncHud[team], "%d / %d", combined, maxcombined);
						}
						else if(lives > 1)
						{
							ShowSyncHudText(clients[i], TeamSyncHud[team], "%d / %d (x%d)", health, maxhealth, lives);
						}
						else
						{
							ShowSyncHudText(clients[i], TeamSyncHud[team], "%d / %d", health, maxhealth);
						}
					}
				}
			}
			
			float refresh = Cvar[RefreshTime].FloatValue;
			if(setting == 2 || nobar)
			{
			}
			else if(count < 3)
			{
				int entity = MaxClients + 1;
				while((entity = FindEntityByClassname(entity, "eyeball_boss")) != -1)
				{
					if(GetEntProp(entity, Prop_Send, "m_iTeamNum") > TFTeam_Blue)
						break;
				}
				
				if(entity == -1)
				{
					entity = FindEntityByClassname(-1, "monster_resource");
					if(!maxcombined)
					{
						if(entity != -1)
							SetEntProp(entity, Prop_Send, "m_iBossHealthPercentageByte", 0, 2);
					}
					else
					{
						if(entity == -1)
						{
							entity = CreateEntityByName("monster_resource");
							DispatchSpawn(entity);
						}
						
						float gameTime = GetGameTime();
						if(healing)
							HealingFor = gameTime + 1.0;
						
						if(HealingFor > gameTime)
						{
							SetEntProp(entity, Prop_Send, "m_iBossState", true);
							refresh = HealingFor - gameTime;
						}
						else
						{
							SetEntProp(entity, Prop_Send, "m_iBossState", false);
						}
						
						int amount;
						if(count == 2)
						{
							amount = SetTeamBasedHealthBar(combined, team);
						}
						else if(combined)
						{
							amount = combined * 255 / maxcombined;
							if(!amount)
							{
								amount = 1;
							}
							else if(amount > 255)
							{
								amount = 255;
							}
						}
						
						SetEntProp(entity, Prop_Send, "m_iBossHealthPercentageByte", amount, 2);
					}
				}
			}
			else if(lastCount < 3)
			{
				int entity = MaxClients + 1;
				while((entity = FindEntityByClassname(entity, "eyeball_boss")) != -1)
				{
					if(GetEntProp(entity, Prop_Send, "m_iTeamNum") > TFTeam_Blue)
						break;
				}
				
				if(entity == -1)
				{
					entity = FindEntityByClassname(-1, "monster_resource");
					if(entity != -1)
						SetEntProp(entity, Prop_Send, "m_iBossHealthPercentageByte", 0, 2);
				}
			}
			
			delete HudTimer[team];
			
			if(health > 0 && RoundStatus != 2)
				HudTimer[team] = CreateTimer(refresh, Gamemode_UpdateHudTimer, team);
		}
	}
}

static int SetTeamBasedHealthBar(int health1, int team1)
{
	int team2;
	for(int i; i < TFTeam_MAX; i++)
	{
		if(i != team1 && HasBoss[i])
		{
			team2 = i;
			break;
		}
	}
	
	int health2 = 1;
	for(int client = 1; client <= MaxClients; client++)
	{
		if(Client(client).IsBoss && GetClientTeam(client) == team2 && IsPlayerAlive(client))
		{
			int health = Client(client).Health;
			if(health > 0)
				health2 += health;
		}
	}
	
	if(team1 > team2)
	{
		if(health1 > health2)
		{
			health2 = RoundToCeil((1.0 - (float(health2) / float(health1) / 2.0)) * 255.0);
		}
		else if(health2)
		{
			health2 = health1 * 255 / health2 / 2;
			if(!health2)
				health2 = 1;
		}
	}
	else if(!health1)
	{
		health2 = 0;
	}
	else if(health2 > health1)
	{
		health2 = RoundToCeil((1.0 - (float(health1) / float(health2) / 2.0)) * 255.0);
	}
	else
	{
		health2 = health2 * 255 / health1 / 2;
		if(!health2)
			health2 = 1;
	}
	
	return health2;
}

static Action Gamemode_UpdateHudTimer(Handle timer, int team)
{
	HudTimer[team] = null;
	Gamemode_UpdateHUD(team);
	return Plugin_Continue;
}

void Gamemode_SetClientGlow(int client, float duration)
{
	float time = GetGameTime() + duration;
	float current = Client(client).GlowFor;
	if(current < time)
		Client(client).GlowFor = time;
}

void Gamemode_PlayerRunCmd(int client, int buttons)
{
	if(IsPlayerAlive(client))
	{
		if(Enabled && RoundStatus == 1 && !Client(client).IsBoss && !Client(client).MinionType)
		{
			int team = GetClientTeam(client);
			if(PlayersAlive[team] < 3)
			{
				TFClassType class = TF2_GetPlayerClass(client);
				TF2Tools_AddCondition(client, (class == TFClass_Scout || class == TFClass_Heavy) ? TFCond_Buffed : TFCond_CritCola, 0.5);
			}
			
			if(PlayersAlive[team] < 2) 
			{
				TF2Tools_AddCondition(client, TFCond_CritOnDamage, 0.5);
				if(Cvar[PlayerGlow].BoolValue)
					Gamemode_SetClientGlow(client, 5.0);
			}
		}
		
		if(Client(client).Glowing)
		{
			if(Client(client).GlowFor < GetGameTime())
			{
				SetEntProp(client, Prop_Send, "m_bGlowEnabled", false, 1);
				Client(client).Glowing = false;
			}
		}
		else if(!GetEntProp(client, Prop_Send, "m_bGlowEnabled", 1) && Client(client).GlowFor > GetGameTime())
		{
			SetEntProp(client, Prop_Send, "m_bGlowEnabled", true, 1);
			Client(client).Glowing = true;
		}
	}
	
	float time = GetEngineTime();
	if(Enabled && RoundStatus == 1 && !Client(client).IsBoss && !Client(client).NoHud && !Client(client).NoDmgHud && !(buttons & IN_SCORE))
	{
		if(Client(client).SapperCooldownFor < time && Client(client).RefreshAt < time)
		{
			Client(client).RefreshAt = time + 0.2;
			
			SetGlobalTransTarget(client);
			
			int target = client;
			if(IsPlayerAlive(client))
			{
				int aim = GetClientAimTarget(client, true);
				if(aim != -1)
				{
					int team = GetClientTeam(client);
					bool show = team == GetClientTeam(aim);
					if(!show && TF2_IsPlayerInCondition(aim, TFCond_Disguised) && GetEntProp(aim, Prop_Send, "m_nDisguiseTeam") == team)
					{
						show = true;
						
						int disguise = GetEntPropEnt(aim, Prop_Send, "m_hDisguiseTarget");
						if(disguise != -1)
							aim = disguise;
					}
					
					if(show)
						target = aim;
				}
			}
			else if(IsClientObserver(client))
			{
				int aim = GetEntPropEnt(client, Prop_Send, "m_hObserverTarget");
				if(aim != client && aim > 0 && aim <= MaxClients && IsClientInGame(aim))
				{
					int team = GetClientTeam(client);
					if(team == TFTeam_Spectator || team == GetClientTeam(aim))
						target = aim;
				}
			}
			
			SetHudTextParams(-1.0, 0.88, 0.35, 90, 255, 90, 255, 0, 0.35, 0.0, 0.1);
			if(target == client)
			{
				ShowSyncHudText(client, PlayerHud, "%t", "Current Stats Hud", Client(client).TotalDamage, Client(client).TotalHealing, Client(client).TotalAssist);
			}
			else
			{
				ShowSyncHudText(client, PlayerHud, "%t", "Viewing Stats Hud", target, Client(target).TotalDamage, Client(target).TotalHealing, Client(target).TotalAssist);
			}
		}
	}
	
	if(Client(client).OverlayFor && Client(client).OverlayFor < time)
	{
		Client(client).OverlayFor = 0.0;

		SetVariantString(NULL_STRING);
		AcceptEntityInput(client, "SetScriptOverlayMaterial", client, client);
	}
}

void Gamemode_ConditionAdded(int client, TFCond cond)
{
	if(cond == TFCond_Disguised && Cvar[DisguiseModels].BoolValue)
		TriggerTimer(CreateTimer(0.1, Gamemode_DisguiseTimer, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE | TIMER_REPEAT));
}

static Action Gamemode_DisguiseTimer(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if(client)
	{
		if(TF2_IsPlayerInCondition(client, TFCond_Disguised))
		{
			int target = GetEntPropEnt(client, Prop_Send, "m_hDisguiseTarget");
			if(target != -1 && GetEntProp(target, Prop_Send, "m_iClass") == GetEntProp(client, Prop_Send, "m_nDisguiseClass"))
			{
				bool team = view_as<bool>(GetClientTeam(client) % 2);
				
				static char model[PLATFORM_MAX_PATH];
				GetEntPropString(team ? client : target, Prop_Data, "m_ModelName", model, sizeof(model));
				if(model[0])
					SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", PrecacheModel(model), _, 0);
				
				GetEntPropString(team ? target : client, Prop_Data, "m_ModelName", model, sizeof(model));
				if(model[0])
					SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", PrecacheModel(model), _, 3);
			}
			else
			{
				SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", 0, _, 0);
				SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", 0, _, 3);
			}

			return Plugin_Continue;
		}
		
		SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", 0, _, 0);
		SetEntProp(client, Prop_Send, "m_nModelIndexOverrides", 0, _, 3);
	}
	return Plugin_Stop;
}
