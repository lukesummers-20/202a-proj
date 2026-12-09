module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [2:0] {S_IDLE, S_STA, S_BIT, S_ACK, S_STO, S_HOLD} state_t;

  state_t      st;
  logic [1:0]  q;
  logic [2:0]  bcnt;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic        en, ien, if_flag, tip, al, busy, rxack;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [7:0]  txr, rxr, rsh;
  logic        sda_prev;

  logic acc, cr_wr, cmd_go, run, hold_wait, adv, tick, qmid;
  logic w_scl, w_sda, bitval, arb_chk, lost_now, stop_other, lost;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign cr_wr     = acc & we_i & (adr_i == 3'd4);
  assign cmd_go    = cr_wr & en & ~tip & (dat_i[6] | dat_i[5] | dat_i[4]);
  assign run       = (st != S_IDLE) && (st != S_HOLD);
  assign hold_wait = w_scl & ~scl_i;
  assign tick      = (cnt == prer);
  assign adv       = run & ~hold_wait & tick;
  assign qmid      = (q == 2'd1) || (q == 2'd2);
  assign bitval    = c_rd | txr[bcnt];

  assign arb_chk   = ((st == S_BIT) && !c_rd && txr[bcnt] && qmid) ||
                     ((st == S_ACK) && c_rd && c_ack && qmid);
  assign lost_now  = arb_chk & scl_i & ~sda_i;
  assign stop_other = tip & (st != S_STO) & scl_i & ~sda_prev & sda_i;
  assign lost      = tip & (lost_now | stop_other);

  // Combinational line drive requests for the current state
  always_comb begin
    w_scl = 1'b1;
    w_sda = 1'b1;
    case (st)
      S_IDLE: begin w_scl = 1'b1; w_sda = 1'b1; end
      S_HOLD: begin w_scl = 1'b0; w_sda = 1'b1; end
      S_STA: begin
        case (q)
          2'd0:    begin w_scl = 1'b0; w_sda = 1'b1; end
          2'd1:    begin w_scl = 1'b1; w_sda = 1'b1; end
          2'd2:    begin w_scl = 1'b1; w_sda = 1'b0; end
          default: begin w_scl = 1'b0; w_sda = 1'b0; end
        endcase
      end
      S_BIT: begin
        w_scl = qmid;
        w_sda = bitval;
      end
      S_ACK: begin
        w_scl = qmid;
        w_sda = c_rd ? c_ack : 1'b1;
      end
      S_STO: begin
        case (q)
          2'd0:    begin w_scl = 1'b0; w_sda = 1'b0; end
          2'd1:    begin w_scl = 1'b1; w_sda = 1'b0; end
          default: begin w_scl = 1'b1; w_sda = 1'b1; end
        endcase
      end
      default: begin w_scl = 1'b1; w_sda = 1'b1; end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rsh      <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      if_flag  <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      st       <= S_IDLE;
      q        <= 2'd0;
      bcnt     <= 3'd7;
      cnt      <= 16'd0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      inta_o   <= 1'b0;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
      sda_prev <= 1'b1;
    end else begin
      ack_o    <= acc;
      sda_prev <= sda_i;
      scl_o    <= w_scl;
      sda_o    <= w_sda;
      inta_o   <= if_flag & ien;

      // bus status tracking (START / STOP seen on the bus)
      if (scl_i && sda_prev && !sda_i)
        busy <= 1'b1;
      else if (scl_i && !sda_prev && sda_i)
        busy <= 1'b0;

      // register read
      if (acc && !we_i) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= {en, ien, 6'b0};
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, if_flag};
          default: dat_o <= 8'h00;
        endcase
      end

      // register write
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
          3'd3: txr <= dat_i;
          3'd4: if (dat_i[0]) if_flag <= 1'b0;
          default: ;
        endcase
      end

      // prescale timer
      if (!run || adv)
        cnt <= 16'd0;
      else if (!hold_wait)
        cnt <= cnt + 16'd1;

      // command handling and I2C sequencer
      if (cmd_go) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        tip   <= 1'b1;
        if (dat_i[7]) begin
          al <= 1'b0;
          st <= S_STA;
          q  <= (st == S_HOLD) ? 2'd0 : 2'd1;
        end else if (dat_i[5] | dat_i[4]) begin
          st   <= S_BIT;
          q    <= 2'd0;
          bcnt <= 3'd7;
        end else begin
          st <= S_STO;
          q  <= 2'd0;
        end
      end else if (lost) begin
        st      <= S_IDLE;
        q       <= 2'd0;
        tip     <= 1'b0;
        al      <= 1'b1;
        if_flag <= 1'b1;
      end else if (adv) begin
        case (st)
          S_STA: begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (c_rd | c_wr) begin
                st   <= S_BIT;
                bcnt <= 3'd7;
              end else if (c_sto) begin
                st <= S_STO;
              end else begin
                st      <= S_HOLD;
                tip     <= 1'b0;
                if_flag <= 1'b1;
              end
            end else begin
              q <= q + 2'd1;
            end
          end

          S_BIT: begin
            if (q == 2'd2) begin
              if (c_rd) begin
                rsh <= {rsh[6:0], sda_i};
                if (bcnt == 3'd0) rxr <= {rsh[6:0], sda_i};
              end
              q <= q + 2'd1;
            end else if (q == 2'd3) begin
              q <= 2'd0;
              if (bcnt == 3'd0)
                st <= S_ACK;
              else
                bcnt <= bcnt - 3'd1;
            end else begin
              q <= q + 2'd1;
            end
          end

          S_ACK: begin
            if (q == 2'd2) begin
              if (c_wr) rxack <= sda_i;
              q <= q + 2'd1;
            end else if (q == 2'd3) begin
              q <= 2'd0;
              if (c_sto) begin
                st <= S_STO;
              end else begin
                st      <= S_HOLD;
                tip     <= 1'b0;
                if_flag <= 1'b1;
              end
            end else begin
              q <= q + 2'd1;
            end
          end

          S_STO: begin
            if (q == 2'd2) begin
              st      <= S_IDLE;
              q       <= 2'd0;
              tip     <= 1'b0;
              if_flag <= 1'b1;
            end else begin
              q <= q + 2'd1;
            end
          end

          default: ;
        endcase
      end
    end
  end

endmodule
