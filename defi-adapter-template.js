/**
 * @param {Object} config - Configuration object
 * @param {Object} config.apiKey - Api Key to authenticate to the Defi exchange
 * @param {String} config.apiSecret - Api Secret to authenticate to the Defi exchange
 * @param {Object} config.exchange - Defi exchange to interact with (e.g. Uniswap, SushiSwap)
 * @param {Function} config.logger - Logger function to print console logs
 * @param {Object} config.webhook - Webhook object to send notifications (optional)
 * @param {String} config.webhook.url - Webhook URL to send notifications
 * @param {Object} config.webhook.headers - Webhook headers to send notifications (optional)
 * @returns {Object} Adapter object with methods to interact with the Defi exchange
 */

const DefiAdapter = (config) => {
  // Initialize exchange and logger
  const { exchange, logger } = config;
  if (!logger || typeof logger.info !== 'function') {
    throw new Error('Logger must be provided with info method');
  }
  logger.info(`Initializing Defi adapter for ${exchange}`);

  // Validate required config fields
  if (!config.apiKey) {
    throw new Error('API key is required');
  }
  if (!config.apiSecret) {
    throw new Error('API secret is required');
  }

  const apiKey = config.apiKey;
  const apiSecret = config.apiSecret;

  // Set up webhook with validation
  let webhook = null;
  if (config.webhook) {
    if (!config.webhook.url) {
      throw new Error('Webhook URL is required when webhook is provided');
    }
    webhook = {
      url: config.webhook.url,
      headers: config.webhook.headers || {},
    };
  }

  // Simulate secure authentication setup
  const authenticate = () => {
    if (!apiKey || !apiSecret) {
      logger.error('Authentication failed: missing credentials');
      throw new Error('Authentication failed');
    }
    logger.info('Authenticated successfully with API key and secret');
    return true;
  };

  // Helper to safely make external calls with error handling
  const makeExternalCall = async (url, options = {}) => {
    try {
      logger.info(`Making external call to ${url}`);
      const response = await fetch(url, {
        ...options,
        headers: {
          'Authorization': `Bearer ${apiKey}`,
          'Content-Type': 'application/json',
          ...options.headers,
        },
      });

      if (!response.ok) {
        const errorText = await response.text();
        logger.error(`External call failed: ${response.status} ${errorText}`);
        throw new Error(`HTTP ${response.status}: ${errorText}`);
      }

      const data = await response.json();
      logger.info(`External call succeeded: ${url}`);
      return data;
    } catch (error) {
      logger.error(`External request failed: ${error.message}`);
      if (webhook) {
        await fetch(webhook.url, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', ...webhook.headers },
          body: JSON.stringify({
            event: 'external_call_failed',
            error: error.message,
            timestamp: new Date().toISOString(),
          }),
        }).catch((webhookError) => {
          logger.error(`Failed to send webhook notification: ${webhookError.message}`);
        });
      }
      throw error;
    }
  };

  // Define adapter methods
  const adapter = {
    fetchTokenBalances: async (walletAddress) => {
      if (!walletAddress) {
        logger.error('fetchTokenBalances: walletAddress is required');
        throw new Error('Wallet address is required');
      }

      try {
        authenticate();
        logger.info(`Fetching token balances for ${walletAddress}`);
        // Simulated API call
        const balances = await makeExternalCall(
          `https://api.convexfinance.com/v1/wallet/${walletAddress}/balances`
        );
        return balances;
      } catch (error) {
        logger.error(`Failed to fetch token balances: ${error.message}`);
        throw error;
      }
    },

    deposit: async (token, amount, poolId) => {
      if (!token || !amount || !poolId) {
        logger.error('deposit: token, amount, and poolId are required');
        throw new Error('Token, amount, and poolId are required');
      }

      if (amount <= 0) {
        logger.error('deposit: amount must be greater than 0');
        throw new Error('Amount must be greater than 0');
      }

      try {
        authenticate();
        logger.info(`Depositing ${amount} ${token} to pool ${poolId}`);
        const result = await makeExternalCall(
          'https://api.convexfinance.com/v1/deposit',
          {
            method: 'POST',
            body: JSON.stringify({ token, amount, poolId }),
          }
        );

        if (webhook) {
          await fetch(webhook.url, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...webhook.headers },
            body: JSON.stringify({
              event: 'deposit_completed',
              token,
              amount,
              poolId,
              txHash: result.txHash,
              timestamp: new Date().toISOString(),
            }),
          }).catch((err) => logger.error(`Webhook send failed: ${err.message}`));
        }

        return result;
      } catch (error) {
        logger.error(`Deposit failed: ${error.message}`);
        throw error;
      }
    },

    withdraw: async (token, amount, poolId) => {
      if (!token || !amount || !poolId) {
        logger.error('withdraw: token, amount, and poolId are required');
        throw new Error('Token, amount, and poolId are required');
      }

      if (amount <= 0) {
        logger.error('withdraw: amount must be greater than 0');
        throw new Error('Amount must be greater than 0');
      }

      try {
        authenticate();
        logger.info(`Withdrawing ${amount} ${token} from pool ${poolId}`);
        const result = await makeExternalCall(
          'https://api.convexfinance.com/v1/withdraw',
          {
            method: 'POST',
            body: JSON.stringify({ token, amount, poolId }),
          }
        );

        if (webhook) {
          await fetch(webhook.url, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...webhook.headers },
            body: JSON.stringify({
              event: 'withdrawal_completed',
              token,
              amount,
              poolId,
              txHash: result.txHash,
              timestamp: new Date().toISOString(),
            }),
          }).catch((err) => logger.error(`Webhook send failed: ${err.message}`));
        }

        return result;
      } catch (error) {
        logger.error(`Withdrawal failed: ${error.message}`);
        throw error;
      }
    },

    claimRewards: async (poolId) => {
      if (!poolId) {
        logger.error('claimRewards: poolId is required');
        throw new Error('Pool ID is required');
      }

      try {
        authenticate();
        logger.info(`Claiming rewards for pool ${poolId}`);
        const result = await makeExternalCall(
          'https://api.convexfinance.com/v1/rewards/claim',
          {
            method: 'POST',
            body: JSON.stringify({ poolId }),
          }
        );

        if (webhook) {
          await fetch(webhook.url, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...webhook.headers },
            body: JSON.stringify({
              event: 'rewards_claimed',
              poolId,
              rewards: result.rewards,
              txHash: result.txHash,
              timestamp: new Date().toISOString(),
            }),
          }).catch((err) => logger.error(`Webhook send failed: ${err.message}`));
        }

        return result;
      } catch (error) {
        logger.error(`Reward claim failed: ${error.message}`);
        throw error;
      }
    },

    getStakeStatus: async (poolId, walletAddress) => {
      if (!poolId || !walletAddress) {
        logger.error('getStakeStatus: poolId and walletAddress are required');
        throw new Error('Pool ID and wallet address are required');
      }

      try {
        authenticate();
        logger.info(`Fetching stake status for ${walletAddress} in pool ${poolId}`);
        const status = await makeExternalCall(
          `https://api.convexfinance.com/v1/pool/${poolId}/stake/${walletAddress}`
        );
        return status;
      } catch (error) {
        logger.error(`Failed to fetch stake status: ${error.message}`);
        throw error;
      }
    },

    getRewardRates: async (poolId) => {
      if (!poolId) {
        logger.error('getRewardRates: poolId is required');
        throw new Error('Pool ID is required');
      }

      try {
        authenticate();
        logger.info(`Fetching reward rates for pool ${poolId}`);
        const rates = await makeExternalCall(
          `https://api.convexfinance.com/v1/pool/${poolId}/rewards`
        );
        return rates;
      } catch (error) {
        logger.error(`Failed to fetch reward rates: ${error.message}`);
        throw error;
      }
    },
  };

  return adapter;
};

module.exports = DefiAdapter;