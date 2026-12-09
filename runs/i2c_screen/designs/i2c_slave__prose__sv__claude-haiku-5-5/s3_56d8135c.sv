module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        S_IDLE, S_RX, S_ACK0, S_ACK1, S_ACK2, S_TX, S_TXACK
    } state_t;

    typedef enum logic [1:0] {
        K_ADDR, K_PTR, K_WDATA, K_RD
    } kind_t;

    state_t      state;
    kind_t       kind;
    logic [3:0]  bitcnt;
    logic [7:0]  sh;
    logic [7:0]  ptr;
    logic        ack_v;
    logic [7:0]  r0, r1, r2, r3;

    // Glitch filters: input must hold a new value for 5 consecutive clk samples
    logic       scl_f, sda_f;
    logic [2:0] scl_cnt, sda_cnt;
    logic       scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_f   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_f   <= 1'b1;
            sda_cnt <= 3'd0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (scl != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end
            if (sda_i != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_i;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    logic scl_rise, scl_fall, start_ev, stop_ev;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = ~sda_f & sda_p & scl_f;
        stop_ev  = sda_f & ~sda_p & scl_f;
    end

    logic [7:0] byte_full;
    always_comb begin
        byte_full = {sh[6:0], sda_f};
    end

    // Read value of the register selected by the pointer
    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = r0;
            8'd1:    rdval = r1;
            8'd2:    rdval = r2;
            8'd3:    rdval = r3;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            kind   <= K_ADDR;
            bitcnt <= 4'd0;
            sh     <= 8'd0;
            ptr    <= 8'd0;
            ack_v  <= 1'b0;
            sda_o  <= 1'b1;
            r0     <= 8'd0;
            r1     <= 8'd0;
            r2     <= 8'd0;
            r3     <= 8'd0;
        end else if (start_ev) begin
            state  <= S_RX;
            kind   <= K_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_ev) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore the bus until the next START
                end

                S_RX: begin
                    if (scl_rise) begin
                        if (bitcnt == 4'd7) begin
                            // last bit of the byte: act on it
                            bitcnt <= 4'd0;
                            state  <= S_ACK0;
                            case (kind)
                                K_ADDR: begin
                                    if (byte_full[7:1] == 7'h3C) begin
                                        ack_v <= 1'b0;
                                        kind  <= byte_full[0] ? K_RD : K_PTR;
                                    end else begin
                                        ack_v <= 1'b1;
                                    end
                                end
                                K_PTR: begin
                                    ptr   <= byte_full;
                                    ack_v <= 1'b0;
                                    kind  <= K_WDATA;
                                end
                                K_WDATA: begin
                                    ack_v <= 1'b0;
                                    ptr   <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: r0 <= byte_full;
                                        8'd1: r1 <= byte_full;
                                        8'd2: r2 <= byte_full;
                                        8'd3: r3 <= byte_full;
                                        default: ;
                                    endcase
                                end
                                default: ack_v <= 1'b1;
                            endcase
                        end else begin
                            sh     <= byte_full;
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                S_ACK0: begin
                    if (scl_fall) begin
                        sda_o <= ~ack_v;
                        state <= S_ACK1;
                    end
                end

                S_ACK1: begin
                    if (scl_rise) begin
                        state <= S_ACK2;
                    end
                end

                S_ACK2: begin
                    if (scl_fall) begin
                        if (ack_v) begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end else if (kind == K_RD) begin
                            sda_o  <= rdval[7];
                            bitcnt <= 4'd1;
                            state  <= S_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            state  <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_TXACK;
                        end else begin
                            sda_o  <= rdval[3'd7 - bitcnt[2:0]];
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                S_TXACK: begin
                    if (scl_rise) begin
                        ptr    <= ptr + 8'd1;
                        bitcnt <= 4'd0;
                        if (sda_f == 1'b0) begin
                            state <= S_TX;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

endmodule
