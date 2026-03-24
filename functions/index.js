const functions = require('firebase-functions');
const admin = require('firebase-admin');
const twilio = require('twilio');

// Initialize Firebase Admin SDK with proper service account
admin.initializeApp({
  credential: admin.credential.applicationDefault(),
  projectId: 'your-firebase-project-id',
});

// Use Firestore to persist magic link sessions
const db = admin.firestore();

// Initialize Twilio client
const twilioClient = twilio(
  functions.config().twilio.account_sid,
  functions.config().twilio.auth_token
);

// Test credentials for emulator (these don't send real SMS)
const isEmulator = process.env.FUNCTIONS_EMULATOR === 'true';
const testTwilioClient = isEmulator ? twilio(
  'YOUR-TWILIO-ACCOUNT-SID', // Updated Account SID
  'test_auth_token_32_characters_long' // Test Auth Token
) : twilioClient;

// Generate a random bright color for visual linking
function generateRandomColor() {
  const colors = [
    '#FF00FF', // Magenta
    '#00FFFF', // Cyan
    '#FFFF00', // Yellow
    '#FF0000', // Red
    '#00FF00', // Green
    '#0000FF', // Blue
    '#FF8000', // Orange
    '#8000FF', // Purple
    '#FF0080', // Pink
    '#80FF00', // Lime
  ];
  return colors[Math.floor(Math.random() * colors.length)];
}

// Cloud Function triggered when a new user is created
exports.createUserProfile = functions.auth.user().onCreate((user) => {
  const { uid, email } = user;

  // Create user profile document in Firestore
  const userRef = admin.firestore().collection('users').doc(uid);

  return userRef.set({
    uid: uid,
    email: email,
    greetingName: '',
    partySize: null, // Will be set when user first checks in
    randomColor: generateRandomColor(),
    roles: {
      admin: false
    }
  }).then(() => {
    console.log(`User profile created for: ${email} with UID: ${uid}`);
    return null;
  }).catch((error) => {
    console.error(`Error creating user profile for ${email}:`, error);
    throw error;
  });
});

// Simple test function to debug authentication
exports.testAuth = functions.https.onCall(async (data, context) => {
  try {
    console.log('TEST AUTH - Auth exists:', !!context.auth);
    
    if (!context.auth) {
      console.log('TEST AUTH - No auth context');
      return { error: 'No auth context', success: false };
    }
    
    console.log('TEST AUTH - UID:', context.auth.uid);
    console.log('TEST AUTH - Token exists:', !!context.auth.token);
    
    return { 
      success: true, 
      uid: context.auth.uid,
      email: context.auth.token?.email || 'No email'
    };
  } catch (error) {
    console.error('TEST AUTH - Error:', error);
    return { error: error.message, success: false };
  }
});

// WORKING SMS FUNCTION - using testSMS name since it works
exports.testSMS = functions.https.onCall(async (data, context) => {
  try {
    console.log('TEST SMS - Starting SMS function...');
    console.log('TEST SMS - Auth exists:', !!context.auth);
    
    if (!context.auth) {
      console.log('TEST SMS - No auth context');
      return { error: 'No auth context', success: false };
    }
    
    console.log('TEST SMS - UID:', context.auth.uid);

    // Verify caller is a volunteer or admin before sending SMS
    const callerDoc = await db.collection('users').doc(context.auth.uid).get();
    if (!callerDoc.exists) {
      return { error: 'User profile not found', success: false };
    }
    const callerData = callerDoc.data();
    const currentYear = new Date().getFullYear();
    const isVolunteerOrAdmin = callerData.roles &&
      (callerData.roles[\`volunteer_\${currentYear}\`] === true ||
       callerData.roles[\`admin_\${currentYear}\`] === true ||
       callerData.roles.admin === true);
    if (!isVolunteerOrAdmin) {
      console.log('TEST SMS - User is not a volunteer or admin, denying');
      return { error: 'Only volunteers and admins can send SMS', success: false };
    }

    console.log('TEST SMS - Received data:', data);
    
    const { phoneNumber, checkInId } = data;
    
    if (!phoneNumber) {
      return { error: 'Phone number required', success: false };
    }

    // Use a transaction to prevent race conditions in SMS deduplication
    const currentYear = new Date().getFullYear();
    const db = admin.firestore();
    
    // Create a unique SMS tracking document ID based on phone number and year
    const smsTrackingId = `${phoneNumber}_${currentYear}`;
    const smsTrackingRef = db.collection('smsTracking').doc(smsTrackingId);
    
    try {
      const result = await db.runTransaction(async (transaction) => {
        // Check if SMS tracking document exists
        const smsTrackingDoc = await transaction.get(smsTrackingRef);
        
        if (smsTrackingDoc.exists) {
          console.log(`TEST SMS - SMS already sent to ${phoneNumber} for event year ${currentYear}, skipping (transaction)`);
          return { 
            success: true, 
            messageSid: 'duplicate_skipped',
            message: 'SMS already sent to this number for this event year',
            skipped: true
          };
        }
        
        // Create the SMS tracking document to claim this phone number
        transaction.set(smsTrackingRef, {
          phoneNumber: phoneNumber,
          eventYear: currentYear,
          timestamp: admin.firestore.FieldValue.serverTimestamp(),
          checkInId: checkInId
        });
        
        return { proceed: true };
      });
      
      // If transaction returned skipped result, return it
      if (result.skipped) {
        return result;
      }
      
    } catch (error) {
      console.error('TEST SMS - Transaction failed:', error);
      // Fall back to original check if transaction fails
      const existingSMSQuery = await admin.firestore()
        .collection('checkIns')
        .where('phoneNumber', '==', phoneNumber)
        .where('noAppUser', '==', true)
        .where('eventYear', '==', currentYear)
        .where('smsSent', '==', true)
        .limit(1)
        .get();

      if (!existingSMSQuery.empty) {
        console.log(`TEST SMS - SMS already sent to ${phoneNumber} for event year ${currentYear}, skipping (fallback)`);
        return { 
          success: true, 
          messageSid: 'duplicate_skipped',
          message: 'SMS already sent to this number for this event year'
        };
      }
    }
    
    // Format phone number for SMS (ensure it starts with +1 for US numbers)
    let formattedPhone = phoneNumber.replace(/\D/g, ''); // Remove non-digits
    if (formattedPhone.length === 10) {
      formattedPhone = '+1' + formattedPhone;
    } else if (formattedPhone.length === 11 && formattedPhone.startsWith('1')) {
      formattedPhone = '+' + formattedPhone;
    }

    // PRODUCTION MODE: Send to actual volunteer phone numbers
    const isTrial = false; // Production mode - US A2P 10DLC registration complete
    const originalPhone = formattedPhone;
    if (isTrial) {
      formattedPhone = '+1YOUR-PHONE-NUMBER'; // Verified test phone number (not used in production)
      console.log(`TEST SMS - [TRIAL MODE] Overriding recipient: ${originalPhone} -> ${formattedPhone}`);
    }

    // Create the SMS message
    let message = `Welcome to Doors Open ${currentYear}. For 2026, we're working on a companion mobile app to make learning about sites near you, navigating to them, checking-in with Doors Open volunteers, and building community greener and more convenient. But did you know that to get an app on the Play Store, we need to find at least 12 Android testers? So if you have an Android phone and would be game to provide feedback on our app preview version, please let us know by sending a text to Anthony here: YOUR-PHONE-NUMBER. Thanks!`;
    
    if (isTrial && originalPhone !== formattedPhone) {
      message += `\n\n[TEST MODE: This SMS was intended for ${originalPhone}]`;
    }

    // Send SMS using Twilio
    console.log(`TEST SMS - Sending real SMS to ${formattedPhone}`);
    const result = await twilioClient.messages.create({
      body: message,
      from: '+1YOUR-TWILIO-NUMBER', // Production Twilio phone number (US A2P 10DLC registered)
      to: formattedPhone
    });
    
    console.log(`TEST SMS - SMS sent successfully! SID: ${result.sid}`);
    
    // Update the check-in record to indicate SMS was sent
    await admin.firestore()
      .collection('checkIns')
      .doc(checkInId)
      .update({
        smsSent: true,
        smsTimestamp: admin.firestore.FieldValue.serverTimestamp(),
        smsMessageSid: result.sid
      });
    
    // Update the SMS tracking document with the message SID
    await smsTrackingRef.update({
      smsSent: true,
      smsTimestamp: admin.firestore.FieldValue.serverTimestamp(),
      smsMessageSid: result.sid
    });
    
    return { 
      success: true, 
      messageSid: result.sid,
      message: 'SMS sent successfully'
    };
  } catch (error) {
    console.error('TEST SMS - Error:', error);
    return { error: error.message, success: false };
  }
});

// Cloud Function to send SMS to non-app users after check-in
exports.sendWelcomeSMS = functions.https.onCall(async (data, context) => {
  console.log('SMS Function - Starting...');
  console.log('SMS Function - Received data:', data);
  console.log('SMS Function - Context exists:', !!context);
  console.log('SMS Function - Auth exists:', !!context?.auth);
  
  // Simple auth check like testAuth
  if (!context.auth) {
    console.log('SMS Function - No auth context');
    throw new functions.https.HttpsError('unauthenticated', 'User must be authenticated');
  }
  
  console.log('SMS Function - Auth OK, UID:', context.auth.uid);

  // Check if user is a volunteer (temporarily disabled for testing)
  console.log(`SMS request from user: ${context.auth.uid}`);
  
  // TEMPORARILY DISABLED: Skip volunteer check for testing
  const skipVolunteerCheck = false;
  
  if (!skipVolunteerCheck) {
    const currentYear = new Date().getFullYear();
    const userDoc = await admin.firestore()
      .collection('users')
      .doc(context.auth.uid)
      .get();
    
    if (!userDoc.exists) {
      throw new functions.https.HttpsError('not-found', 'User profile not found');
    }

    const userData = userDoc.data();
    const isVolunteer = userData.roles && userData.roles[`volunteer_${currentYear}`] === true;
    
    if (!isVolunteer) {
      throw new functions.https.HttpsError('permission-denied', 'Only volunteers can send SMS');
    }
  } else {
    console.log('Volunteer check skipped for testing');
  }

  const { phoneNumber, checkInId } = data;

  if (!phoneNumber || !checkInId) {
    throw new functions.https.HttpsError('invalid-argument', 'Phone number and check-in ID are required');
  }

  try {
    // Verify the check-in exists and was created by this volunteer
    const checkInDoc = await admin.firestore()
      .collection('checkIns')
      .doc(checkInId)
      .get();

    if (!checkInDoc.exists) {
      throw new functions.https.HttpsError('not-found', 'Check-in record not found');
    }

    const checkInData = checkInDoc.data();
    if (checkInData.volunteerId !== context.auth.uid) {
      throw new functions.https.HttpsError('permission-denied', 'Can only send SMS for your own check-ins');
    }

    // Format phone number for SMS (ensure it starts with +1 for US numbers)
    let formattedPhone = phoneNumber.replace(/\D/g, ''); // Remove non-digits
    if (formattedPhone.length === 10) {
      formattedPhone = '+1' + formattedPhone;
    } else if (formattedPhone.length === 11 && formattedPhone.startsWith('1')) {
      formattedPhone = '+' + formattedPhone;
    } else {
      throw new functions.https.HttpsError('invalid-argument', 'Invalid phone number format');
    }

    // PRODUCTION MODE: Send to actual volunteer phone numbers
    // US A2P 10DLC registration complete
    const isTrial = false; // Production mode enabled
    const originalPhone = formattedPhone;
    if (isTrial) {
      formattedPhone = '+1YOUR-PHONE-NUMBER'; // Verified test phone number (not used in production)
      console.log(`[TRIAL MODE] Overriding recipient: ${originalPhone} -> ${formattedPhone}`);
    }

    // Create the SMS message
    const currentYear = new Date().getFullYear();
    let message = `Welcome to Doors Open ${currentYear}. For 2026, we're working on a companion mobile app to make learning about sites near you, navigating to them, checking-in with Doors Open volunteers, and building community greener and more convenient. But did you know that to get an app on the Play Store, we need to find at least 12 Android testers? So if you have an Android phone and would be game to provide feedback on our app preview version, please let us know by sending a text to Anthony here: YOUR-PHONE-NUMBER. Thanks!`;
    
    // Add testing info if in trial mode
    if (isTrial && originalPhone !== formattedPhone) {
      message += `\n\n[TEST MODE: This SMS was intended for ${originalPhone}]`;
    }
    
    // Option 2: Include both store links directly (uncomment to use)
    // const message = `Welcome to Doors Open ${currentYear}. Want to open more doors today? Download our free app:\niOS: [APP_STORE_LINK]\nAndroid: [PLAY_STORE_LINK]`;

    // Send SMS using Twilio
    // For testing: Always send real SMS (even in emulator) when we have real credentials
    const hasRealCredentials = functions.config().twilio.account_sid.startsWith('AC');
    
    let result;
    if (isEmulator && !hasRealCredentials) {
      // Only simulate if we don't have real credentials
      console.log(`[EMULATOR] Would send SMS to ${formattedPhone}: ${message}`);
      result = {
        sid: 'test_message_sid_' + Date.now(),
        status: 'queued'
      };
    } else {
      // Send real SMS (works in both emulator and production with real credentials)
      console.log(`[${isEmulator ? 'EMULATOR' : 'PRODUCTION'}] Sending real SMS to ${formattedPhone}`);
      result = await twilioClient.messages.create({
        body: message,
        from: '+1YOUR-TWILIO-NUMBER', // Production Twilio phone number (US A2P 10DLC registered)
        to: formattedPhone
      });
      console.log(`[${isEmulator ? 'EMULATOR' : 'PRODUCTION'}] SMS sent successfully! SID: ${result.sid}`);
    }

    console.log(`SMS sent successfully to ${formattedPhone}. Message SID: ${result.sid}`);

    // Update the check-in record to indicate SMS was sent
    await admin.firestore()
      .collection('checkIns')
      .doc(checkInId)
      .update({
        smsSent: true,
        smsTimestamp: admin.firestore.FieldValue.serverTimestamp(),
        smsMessageSid: result.sid
      });

    return {
      success: true,
      messageSid: result.sid,
      message: 'SMS sent successfully'
    };

  } catch (error) {
    console.error('Error sending SMS:', error);
    
    if (error instanceof functions.https.HttpsError) {
      throw error;
    }
    
    // Handle Twilio-specific errors
    if (error.code === 21614) {
      throw new functions.https.HttpsError('invalid-argument', 'Invalid phone number');
    } else if (error.code === 21408) {
      throw new functions.https.HttpsError('permission-denied', 'Permission to send SMS to this number denied');
    }
    
    throw new functions.https.HttpsError('internal', 'Failed to send SMS');
  }
});

// Cloud Function for admin-initiated user deletion (equivalent to user self-deletion)
exports.adminDeleteUser = functions.https.onCall(async (data, context) => {
  try {
    console.log('Admin Delete User - Starting...');
    console.log('Admin Delete User - Auth exists:', !!context.auth);
    
    if (!context.auth) {
      console.log('Admin Delete User - No auth context');
      throw new functions.https.HttpsError('unauthenticated', 'User must be authenticated');
    }
    
    console.log('Admin Delete User - Admin UID:', context.auth.uid);
    
    // Verify the requesting user is an admin
    const adminDoc = await admin.firestore()
      .collection('users')
      .doc(context.auth.uid)
      .get();
    
    if (!adminDoc.exists) {
      throw new functions.https.HttpsError('not-found', 'Admin profile not found');
    }

    const adminData = adminDoc.data();
    const currentYear = new Date().getFullYear();
    const isAdmin = adminData.roles && 
      (adminData.roles[`admin_${currentYear}`] === true || adminData.roles.admin === true);
    
    if (!isAdmin) {
      throw new functions.https.HttpsError('permission-denied', 'Only admins can delete users');
    }

    const { userId } = data;
    
    if (!userId) {
      throw new functions.https.HttpsError('invalid-argument', 'User ID is required');
    }

    console.log(`Admin Delete User - Deleting user: ${userId}`);

    // Delete Firestore data first (same as user self-deletion)
    await deleteUserFirestoreData(userId);

    // Delete Firebase Auth account (this is what makes it equivalent to self-deletion)
    try {
      await admin.auth().deleteUser(userId);
      console.log(`Admin Delete User - Firebase Auth account deleted: ${userId}`);
    } catch (authError) {
      console.error(`Admin Delete User - Auth deletion failed for ${userId}:`, authError);
      // Continue - Firestore data is already deleted
    }

    // Note: We cannot clear local app storage or sign out Google sessions
    // from the server side as those are client-side operations.
    // The deleted user will need to sign out manually or restart their app.

    console.log(`Admin Delete User - User ${userId} deleted successfully`);
    
    return {
      success: true,
      message: 'User deleted successfully',
      deletedUserId: userId
    };

  } catch (error) {
    console.error('Admin Delete User - Error:', error);
    
    if (error instanceof functions.https.HttpsError) {
      throw error;
    }
    
    throw new functions.https.HttpsError('internal', 'Failed to delete user');
  }
});

// Helper function to delete user's Firestore data (matches client-side implementation)
async function deleteUserFirestoreData(userId) {
  try {
    console.log(`Deleting Firestore data for user: ${userId}`);
    
    // Delete user profile document
    await admin.firestore().collection('users').doc(userId).delete();
    console.log('User profile deleted');

    // Delete user's check-ins
    const checkInsQuery = await admin.firestore()
      .collection('checkIns')
      .where('explorerId', '==', userId)
      .get();
    
    const checkInBatch = admin.firestore().batch();
    checkInsQuery.docs.forEach(doc => {
      checkInBatch.delete(doc.ref);
    });
    await checkInBatch.commit();
    console.log(`User check-ins deleted: ${checkInsQuery.docs.length} documents`);

    // Delete user's check-in queue entries from all sites
    const sitesQuery = await admin.firestore().collection('sites').get();
    
    const queueBatch = admin.firestore().batch();
    let queueEntriesDeleted = 0;
    
    for (const siteDoc of sitesQuery.docs) {
      const queueDocRef = admin.firestore()
        .collection('sites')
        .doc(siteDoc.id)
        .collection('checkInQueue')
        .doc(userId);
      
      queueBatch.delete(queueDocRef);
      queueEntriesDeleted++;
    }
    await queueBatch.commit();
    console.log(`User check-in queue entries deleted: ${queueEntriesDeleted} documents`);

    // Delete user's chat messages
    const messagesQuery = await admin.firestore()
      .collection('groupChat')
      .where('userId', '==', userId)
      .get();
    
    const messagesBatch = admin.firestore().batch();
    messagesQuery.docs.forEach(doc => {
      messagesBatch.delete(doc.ref);
    });
    await messagesBatch.commit();
    console.log(`User chat messages deleted: ${messagesQuery.docs.length} documents`);

    // Delete user's ratings
    const ratingsQuery = await admin.firestore()
      .collection('ratings')
      .where('userId', '==', userId)
      .get();
    
    const ratingsBatch = admin.firestore().batch();
    ratingsQuery.docs.forEach(doc => {
      ratingsBatch.delete(doc.ref);
    });
    await ratingsBatch.commit();
    console.log(`User ratings deleted: ${ratingsQuery.docs.length} documents`);

    console.log('All Firestore data deleted successfully');
  } catch (error) {
    console.error('Error deleting Firestore data:', error);
    throw error;
  }
}

// Magic Link Authentication Status Endpoints
exports.checkMagicLinkStatus = functions.https.onRequest(async (req, res) => {
  // Enable CORS
  res.set('Access-Control-Allow-Origin', '*');
  res.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.set('Access-Control-Allow-Headers', 'Content-Type');
  
  if (req.method === 'OPTIONS') {
    res.status(200).send('');
    return;
  }
  
  const sessionId = req.query.sessionId;
  if (!sessionId) {
    res.status(400).json({ error: 'sessionId required' });
    return;
  }
  
  try {
    const sessionDoc = await db.collection('magicLinkSessions').doc(sessionId).get();
    const session = sessionDoc.exists ? sessionDoc.data() : null;
    const isAuthenticated = session && session.authenticated;
    
    console.log(`Magic link status check - Session: ${sessionId}`);
    console.log(`Session data:`, session);
    console.log(`Authenticated: ${isAuthenticated}`);
    
    res.json({ 
      authenticated: !!isAuthenticated,
      email: session ? session.email : null,
      timestamp: session ? session.timestamp : null
    });
  } catch (error) {
    console.error('Error checking magic link status:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

exports.setMagicLinkStatus = functions.https.onRequest(async (req, res) => {
  // Enable CORS
  res.set('Access-Control-Allow-Origin', '*');
  res.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.set('Access-Control-Allow-Headers', 'Content-Type');
  
  if (req.method === 'OPTIONS') {
    res.status(200).send('');
    return;
  }
  
  const { sessionId, email, authenticated } = req.body;
  if (!sessionId || !email) {
    res.status(400).json({ error: 'sessionId and email required' });
    return;
  }
  
  try {
    const sessionData = {
      email: email,
      authenticated: authenticated || true,
      timestamp: new Date().toISOString(),
      expiresAt: new Date(Date.now() + 15 * 60 * 1000) // 15 minutes from now
    };
    
    await db.collection('magicLinkSessions').doc(sessionId).set(sessionData);
    
    console.log(`Magic link status set - Session: ${sessionId}, Email: ${email}, Authenticated: ${authenticated}`);
    
    res.json({ success: true });
  } catch (error) {
    console.error('Error setting magic link status:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});

// Create Firebase Auth user and temporary password for magic link authentication
exports.createMagicLinkUser = functions.https.onRequest(async (req, res) => {
  // Enable CORS
  res.set('Access-Control-Allow-Origin', '*');
  res.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.set('Access-Control-Allow-Headers', 'Content-Type');
  
  if (req.method === 'OPTIONS') {
    res.status(200).send('');
    return;
  }
  
  const { sessionId, email } = req.body;
  if (!sessionId || !email) {
    res.status(400).json({ error: 'sessionId and email required' });
    return;
  }
  
  try {
    // Verify the session is authenticated
    const sessionDoc = await db.collection('magicLinkSessions').doc(sessionId).get();
    const session = sessionDoc.exists ? sessionDoc.data() : null;
    
    if (!session || !session.authenticated || session.email !== email) {
      res.status(401).json({ error: 'Session not authenticated or email mismatch' });
      return;
    }
    
    // Generate a temporary password for this user
    const tempPassword = require('crypto').randomBytes(24).toString('hex');
    
    // Create or get the Firebase Auth user
    let userRecord;
    try {
      userRecord = await admin.auth().getUserByEmail(email);
      console.log(`Existing user found: ${userRecord.uid}`);
      
      // Update the user's password
      await admin.auth().updateUser(userRecord.uid, {
        password: tempPassword,
        emailVerified: true,
      });
      
    } catch (error) {
      if (error.code === 'auth/user-not-found') {
        // Create new user with temporary password
        userRecord = await admin.auth().createUser({
          email: email,
          password: tempPassword,
          emailVerified: true, // Since they verified via magic link
        });
        console.log(`New user created: ${userRecord.uid}`);
      } else {
        throw error;
      }
    }
    
    console.log(`Temporary password set for user: ${userRecord.uid}`);
    
    res.json({ 
      tempPassword: tempPassword,
      uid: userRecord.uid
    });
    
  } catch (error) {
    console.error('Error creating magic link user:', error);
    res.status(500).json({ error: 'Internal server error' });
  }
});
