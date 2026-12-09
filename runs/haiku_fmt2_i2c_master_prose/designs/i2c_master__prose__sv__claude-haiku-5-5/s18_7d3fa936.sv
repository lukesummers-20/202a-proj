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

  typedef enum logic [3:0] {
    S_IDLE  = 4'd0,
    S_STA_A = 4'd1,
    S_STA_B = 4'd2,
    S_STA_C = 4'd3,
    S_STA_D = 4'd4,
    S_BIT   = 4'd5,
    S_BEND  = 4'd6,
    S_STO_0 = 4'd7,
    S_STO_A = 4'd8,
    S_STO_B = 4'd9,
    S_STO_C = 4'd10
  } state_t;

  state_t      state;
  logic [1:0]  step;
  logic [3:0]  bitcnt;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, sh;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        rxack, busy, al, tip, iflag;
  logic        scl_prev, sda_prev;

  logic        tk, start_det, stop_det, cmd_active, in_stop, arm;
  logic        arb_data, al_stop, al_event, bit_out, acc;
  logic        scl_d, sda_d;
  logic [7:0]  sr;

  always_comb begin
    tk         = (cnt == prer);
    start_det  = scl_i & scl_prev & sda_prev & ~sda_i;
    stop_det   = scl_i & scl_prev & ~sda_prev & sda_i;
    cmd_active = (state != S_IDLE);
    in_stop    = (state == S_STO_0) || (state == S_STO_A) ||
                 (state == S_STO_B) || (state == S_STO_C);
    arm        = (cmd_wr && (bitcnt != 4'd8)) ||
                 (cmd_rd && (bitcnt == 4'd8) && cmd_ack);
    arb_data   = (state == S_BIT) && step[1] && scl_i && sda_o && ~sda_i && arm;
    al_stop    = stop_det && cmd_active && ~in_stop;
    al_event   = arb_data || al_stop;
    if (bitcnt == 4'd8)
      bit_out = cmd_rd ? cmd_ack : 1'b1;
    else
      bit_out = cmd_wr ? sh[7] : 1'b1;
    sr         = {rxack, busy, al, 3'b000, tip, iflag};
    acc        = cyc_i & stb_i & ~ack_o;
  end

  // Next intended values of the open-drain driver outputs
  always_comb begin
    scl_d = scl_o;
    sda_d = sda_o;
    case (state)
      S_STA_A: begin scl_d = scl_o; sda_d = 1'b1; end
      S_STA_B: begin scl_d = 1'b1;  sda_d = 1'b1; end
      S_STA_C: begin scl_d = 1'b1;  sda_d = 1'b0; end
      S_STA_D: begin scl_d = 1'b0;  sda_d = 1'b0; end
      S_BIT:   begin
        scl_d = step[1];
        sda_d = (step == 2'd0) ? sda_o : bit_out;
      end
      S_BEND:  begin scl_d = 1'b0; sda_d = sda_o; end
      S_STO_0: begin scl_d = 1'b0; sda_d = 1'b1; end
      S_STO_A: begin scl_d = 1'b0; sda_d = 1'b0; end
      S_STO_B: begin scl_d = 1'b1; sda_d = 1'b0; end
      S_STO_C: begin scl_d = 1'b1; sda_d = 1'b1; end
      default: begin end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      step     <= 2'd0;
      bitcnt   <= 4'd0;
      cnt      <= 16'd0;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'd0;
      rxr      <= 8'd0;
      sh       <= 8'd0;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'd0;
      inta_o   <= 1'b0;
    end else begin
      scl_prev <= scl_i;
      sda_prev <= sda_i;
      inta_o   <= ien & iflag;

      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // line drivers
      if (al_event) begin
        scl_o <= 1'b1;
        sda_o <= 1'b1;
      end else begin
        scl_o <= scl_d;
        sda_o <= sda_d;
      end

      // command engine
      if (al_event) begin
        state <= S_IDLE;
        tip   <= 1'b0;
        iflag <= 1'b1;
        al    <= 1'b1;
        cnt   <= 16'd0;
      end else if (state == S_IDLE) begin
        cnt <= 16'd0;
      end else if (scl_d && !scl_i) begin
        // clock stretched by slave: hold high-phase count
        cnt <= 16'd0;
      end else if (tk) begin
        cnt <= 16'd0;
        case (state)
          S_STA_A: state <= S_STA_B;
          S_STA_B: state <= S_STA_C;
          S_STA_C: state <= S_STA_D;
          S_STA_D: begin
            if (cmd_wr || cmd_rd) begin
              state  <= S_BIT;
              step   <= 2'd0;
              bitcnt <= 4'd0;
            end else if (cmd_sto) begin
              state <= S_STO_0;
            end else begin
              state <= S_IDLE;
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
          end
          S_BIT: begin
            case (step)
              2'd0: step <= 2'd1;
              2'd1: step <= 2'd2;
              2'd2: begin
                step <= 2'd3;
                if (cmd_wr && (bitcnt == 4'd8))
                  rxack <= sda_i;
                if (cmd_rd && (bitcnt != 4'd8))
                  rxr <= {rxr[6:0], sda_i};
              end
              default: begin
                sh <= {sh[6:0], 1'b0};
                step <= 2'd0;
                if (bitcnt == 4'd8) begin
                  state <= S_BEND;
                end else begin
                  bitcnt <= bitcnt + 4'd1;
                end
              end
            endcase
          end
          S_BEND: begin
            if (cmd_sto) begin
              state <= S_STO_0;
            end else begin
              state <= S_IDLE;
              tip   <= 1'b0;
              iflag <= 1'b1;
            end
          end
          S_STO_0: state <= S_STO_A;
          S_STO_A: state <= S_STO_B;
          S_STO_B: state <= S_STO_C;
          S_STO_C: begin
            state <= S_IDLE;
            tip   <= 1'b0;
            iflag <= 1'b1;
          end
          default: state <= S_IDLE;
        endcase
      end else begin
        cnt <= cnt + 16'd1;
      end

      // bus access
      ack_o <= 1'b0;
      if (acc) begin
        ack_o <= 1'b1;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: begin
              if (dat_i[0])
                iflag <= 1'b0;
              if (en && (state == S_IDLE) && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                cmd_sta <= dat_i[7];
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                tip     <= 1'b1;
                sh      <= txr;
                bitcnt  <= 4'd0;
                step    <= 2'd0;
                cnt     <= 16'd0;
                if (dat_i[7]) begin
                  state <= S_STA_A;
                  al    <= 1'b0;
                end else if (dat_i[5] | dat_i[4]) begin
                  state <= S_BIT;
                end else begin
                  state <= S_STO_0;
                end
              end
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= {en, ien, 6'b000000};
            3'd3: dat_o <= rxr;
            3'd4: dat_o <= sr;
            default: dat_o <= 8'd0;
          endcase
        end
      end
    end
  end

endmodule
