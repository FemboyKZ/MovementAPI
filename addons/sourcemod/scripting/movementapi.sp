#include <sourcemod>

#include <sdkhooks>
#include <dhooks>

#include <movement>
#include <movementapi>


#pragma newdecls required
#pragma semicolon 1



public Plugin myinfo = 
{
	name = "MovementAPI", 
	author = "DanZay, FKZ Fork", 
	description = "Provides API focused on player movement", 
	version = "2.5.6-FKZ",
	url = "https://github.com/FemboyKZ/MovementAPI"
};

GameData gH_GameData;
Handle gH_GetMaxSpeed;
ConVar gCV_WalkableNormal;
ConVar gCV_StandableNormal;
int gI_Cmdnum[MAXPLAYERS + 1];
int gI_TickCount[MAXPLAYERS + 1];

bool gB_Jumped[MAXPLAYERS + 1];
bool gB_HitPerf[MAXPLAYERS + 1];
float gF_NobugLandingOrigin[MAXPLAYERS + 1][3];
float gF_LandingOrigin[MAXPLAYERS + 1][3];
float gF_LandingVelocity[MAXPLAYERS + 1][3];
int gI_LandingTick[MAXPLAYERS + 1];
int gI_LandingCmdNum[MAXPLAYERS + 1];
float gF_TakeoffOrigin[MAXPLAYERS + 1][3];
float gF_TakeoffVelocity[MAXPLAYERS + 1][3];
int gI_TakeoffTick[MAXPLAYERS + 1];
int gI_TakeoffCmdNum[MAXPLAYERS + 1];
bool gB_Turning[MAXPLAYERS + 1];
bool gB_TurningLeft[MAXPLAYERS + 1];

float gF_OldOrigin[MAXPLAYERS + 1][3];
float gF_OldEyeAngles[MAXPLAYERS + 1][3];
// Lost commands skip or repeat cmdnums, so this isn't always gI_Cmdnum - 1.
int gI_OldCmdnum[MAXPLAYERS + 1];
bool gB_OldOnGround[MAXPLAYERS + 1];
bool gB_OldDucking[MAXPLAYERS + 1];
MoveType gMT_OldMovetype[MAXPLAYERS + 1];
// The last type Movement_OnChangeMovetype gave, which can differ from gMT_OldMovetype inside a usercmd.
MoveType gMT_ReportedMovetype[MAXPLAYERS + 1];

#include "movementapi/stocks.sp"
#include "movementapi/forwards.sp"
#include "movementapi/hooks.sp"
#include "movementapi/natives.sp"

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	CreateNatives();
	RegPluginLibrary("movementapi");
	return APLRes_Success;
}

public void OnPluginStart()
{
	gCV_WalkableNormal = FindConVar("sv_walkable_normal");
	gCV_StandableNormal = FindConVar("sv_standable_normal");
	HookEvents();
	CreateGlobalForwards();
	HookEvent("player_spawn", OnPlayerSpawn, EventHookMode_Post);
	HookEvent("player_jump", OnPlayerJump, EventHookMode_Post);
	for (int client = 1; client <= MaxClients; client++)
	{
		if (IsClientInGame(client))
		{
			OnClientPutInServer(client);
		}
	}
}

void HookEvents()
{
	PrepSDKCalls();
	LoadGameMoveOffsets();
	HookGameMovementFunctions();
}

public void OnClientPutInServer(int client)
{
	ResetClientData(client);
	SDKHook(client, SDKHook_PostThinkPost, OnPlayerPostThinkPost);
}

public void OnPlayerPostThinkPost(int client)
{
	if (!IsPlayerAlive(client))
	{
		return;
	}
	
	// Triggers and other plugins can change the movetype after OnPlayerRunCmd.
	CheckNoclip(client);
	CheckGround(client);
	float eyeAngles[3];
	Movement_GetEyeAngles(client, eyeAngles);
	UpdateTurning(client, gF_OldEyeAngles[client], eyeAngles);
	gF_OldEyeAngles[client] = eyeAngles;

	gI_OldCmdnum[client] = gI_Cmdnum[client];
	gB_OldOnGround[client] = Movement_GetOnGround(client);
	gB_OldDucking[client] = gB_Ducking[client];
	gMT_OldMovetype[client] = Movement_GetMovetype(client);
	gB_OldWalkMoved[client] = gB_WalkMoved[client];
}

public void OnPlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(GetEventInt(event, "userid"));
	ResetClientData(client);
}

public void OnPlayerJump(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(GetEventInt(event, "userid"));
	Call_OnPlayerJump(client, gB_Jumpbugged[client]);
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	if (!IsPlayerAlive(client))
	{
		return Plugin_Continue;
	}
	gI_Cmdnum[client] = cmdnum;
	gI_TickCount[client] = tickcount;
	CheckNoclip(client);
	CheckGround(client);
	return Plugin_Continue;
}

float GetMaxSpeed(int client)
{
	return SDKCall(gH_GetMaxSpeed, client);
}

static void PrepSDKCalls()
{
	gH_GameData = LoadGameConfigFile("movementapi.games");
	StartPrepSDKCall(SDKCall_Player);
	PrepSDKCall_SetFromConf(gH_GameData, SDKConf_Virtual, "GetPlayerMaxSpeed");
	PrepSDKCall_SetReturnInfo(SDKType_Float, SDKPass_ByValue);
	gH_GetMaxSpeed = EndPrepSDKCall();
	if (!gH_GetMaxSpeed)
	{
		SetFailState("Failed to prepare GetPlayerMaxSpeed SDKCall.");
	}
}

static void ResetClientData(int client)
{
	gB_Jumped[client] = false;
	gB_HitPerf[client] = false;
	gF_TakeoffOrigin[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gF_TakeoffVelocity[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gI_TakeoffTick[client] = 0;
	gI_TakeoffCmdNum[client] = 0;
	gF_NobugLandingOrigin[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gF_LandingOrigin[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gF_LandingVelocity[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gI_LandingTick[client] = 0;
	gI_LandingCmdNum[client] = 0;
	gB_Turning[client] = false;
	gB_TurningLeft[client] = false;
	
	gF_OldOrigin[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gF_OldEyeAngles[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gI_OldCmdnum[client] = 0;
	gB_OldOnGround[client] = false;
	gB_OldDucking[client] = false;
	gMT_OldMovetype[client] = MOVETYPE_WALK;
	gMT_ReportedMovetype[client] = MOVETYPE_WALK;

	gF_PreLadderMoveVelocity[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gB_TakeoffFromLadder[client] = false;
	gF_TakeoffLadderNormal[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gF_PostLadderMoveVelocity[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gB_ProcessingDuck[client] = false;
	gB_Ducking[client] = false;
	gB_PrevOnGround[client] = false;
	gB_Duckbugged[client] = false;

	gB_Jumpbugged[client] = false;

	gB_WalkMoved[client] = false;
	gF_PostWalkMoveVelocity[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gF_PostAAOrigin[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	gF_PostAAVelocity[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	
	gB_OldWalkMoved[client] = false;

	gI_CollisionCount[client] = 0;
}

static void UpdateTurning(int client, const float oldEyeAngles[3], const float eyeAngles[3])
{
	gB_Turning[client] = eyeAngles[1] != oldEyeAngles[1];
	gB_TurningLeft[client] = eyeAngles[1] < oldEyeAngles[1] - 180
	 || eyeAngles[1] > oldEyeAngles[1] && eyeAngles[1] < oldEyeAngles[1] + 180;
}

static void CheckNoclip(int client)
{
	// Leaving and entering noclip counts for leaving and touching ground is arbitrary.
	// Though this is required for some GOKZ functions to work properly.
	MoveType movetype = Movement_GetMovetype(client);
	if (gMT_ReportedMovetype[client] != movetype)
	{
		// gF_Origin and gF_Velocity are stale outside movement processing.
		float origin[3], velocity[3];
		Movement_GetOrigin(client, origin);
		Movement_GetVelocity(client, velocity);

		// Entering noclip, or leaving it on the ground
		if (movetype == MOVETYPE_NOCLIP || gMT_ReportedMovetype[client] == MOVETYPE_NOCLIP && Movement_GetOnGround(client))
		{
			gF_LandingOrigin[client] = origin;
			gF_NobugLandingOrigin[client] = origin;
			gF_LandingVelocity[client] = velocity;
			gI_LandingTick[client] = gI_TickCount[client];
			gI_LandingCmdNum[client] = gI_Cmdnum[client];
		}
		// Leaving noclip or a ladder in the air, other changes like pausing are not a takeoff
		else if (gMT_ReportedMovetype[client] == MOVETYPE_NOCLIP || gMT_ReportedMovetype[client] == MOVETYPE_LADDER && movetype == MOVETYPE_WALK && !Movement_GetOnGround(client))
		{
			RecordTakeoff(client, origin, velocity, false);
		}
		Call_OnChangeMovetype(client, movetype);
	}
}

static void CheckGround(int client)
{
	// Check if the player somehow leaves the ground outside of movement processing (eg. triggers)
	// The player can't touch the ground outside of movement processing, no need to check for that.
	if (gB_OldOnGround[client] && !Movement_GetOnGround(client))
	{
		float origin[3], velocity[3];
		Movement_GetOrigin(client, origin);
		Movement_GetVelocity(client, velocity);
		LeaveGround(client, origin, velocity);
	}
}

void RecordTakeoff(int client, const float origin[3], const float velocity[3], bool fromLadder, bool jumped = false)
{
	gF_TakeoffOrigin[client] = origin;
	gF_TakeoffVelocity[client] = velocity;
	gI_TakeoffTick[client] = gI_TickCount[client];
	gI_TakeoffCmdNum[client] = gI_Cmdnum[client];
	// OnJump sets these itself before the takeoff.
	if (!jumped)
	{
		gB_Jumped[client] = false;
		gB_HitPerf[client] = false;
	}
	if (fromLadder)
	{
		// Engine refreshes m_vecLadderNormal every laddering tick before any dismount branch.
		GetEntPropVector(client, Prop_Send, "m_vecLadderNormal", gF_TakeoffLadderNormal[client]);
	}
	else
	{
		gF_TakeoffLadderNormal[client] = view_as<float>( { 0.0, 0.0, 0.0 } );
	}
}

void LeaveGround(int client, const float origin[3], const float velocity[3])
{
	RecordTakeoff(client, origin, velocity, false);
	Call_OnStopTouchGround(client, false, false, false);
}
