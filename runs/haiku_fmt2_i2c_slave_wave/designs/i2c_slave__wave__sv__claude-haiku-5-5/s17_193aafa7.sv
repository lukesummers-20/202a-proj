module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2, qq;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            qq  <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == qq) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                qq  <= s2;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end

    assign q = qq;
endmodule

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
        S_IDLE,
        S_RX,
        S_RX_ACK,
        S_TX,
        S_TX_ACK
    } state_t;

    state_t state;
    logic [3:0] bitcnt;
    logic [7:0] sh;
    logic       addr_phase;
    logic       addressed;
    logic       is_read;
    logic       ptr_set;
    logic       ack_ok;
    logic [7:0] ptr;

    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic [7:0] byte_in;
    logic [7:0] tx_byte;

    i2c_glitch_filter u_scl_filt (
        .clk(clk), .rst(rst), .d(scl), .q(scl_f)
    );

    i2c_glitch_filter u_sda_filt (
        .clk(clk), .rst(rst), .d(sda_i), .q(sda_f)
    );

    always_comb begin
        byte_in = {sh[6:0], sda_f};
    end

    always_comb begin
        case (ptr)
            8'd0:    tx_byte = reg0_o;
            8'd1:    tx_byte = reg1_o;
            8'd2:    tx_byte = reg2_o;
            8'd3:    tx_byte = reg3_o;
            8'd4:    tx_byte = reg4_i;
            8'd5:    tx_byte = reg5_i;
            8'd6:    tx_byte = reg6_i;
            8'd7:    tx_byte = reg7_i;
            default: tx_byte = 8'h00;
        endcase
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & sda_p & ~sda_f;
        stop_c   = scl_f & ~sda_p & sda_f;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p      <= 1'b1;
            sda_p      <= 1'b1;
            state      <= S_IDLE;
            bitcnt     <= 4'd0;
            sh         <= 8'd0;
            addr_phase <= 1'b0;
            addressed  <= 1'b0;
            is_read    <= 1'b0;
            ptr_set    <= 1'b0;
            ack_ok     <= 1'b0;
            ptr        <= 8'd0;
            sda_o      <= 1'b1;
            reg0_o     <= 8'd0;
            reg1_o     <= 8'd0;
            reg2_o     <= 8'd0;
            reg3_o     <= 8'd0;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                state      <= S_RX;
                bitcnt     <= 4'd0;
                addr_phase <= 1'b1;
                addressed  <= 1'b0;
                ptr_set    <= 1'b0;
            end else if (stop_c) begin
                state <= S_IDLE;
            end else if (scl_rise) begin
                case (state)
                    S_RX: begin
                        sh     <= {sh[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) begin
                            bitcnt <= 4'd0;
                            if (addr_phase) begin
                                addr_phase <= 1'b0;
                                if (byte_in[7:1] == 7'h3C) begin
                                    addressed <= 1'b1;
                                    is_read   <= byte_in[0];
                                    ack_ok    <= 1'b1;
                                    state     <= S_RX_ACK;
                                end else begin
                                    addressed <= 1'b0;
                                    ack_ok    <= 1'b0;
                                    state     <= S_IDLE;
                                end
                            end else begin
                                ack_ok <= 1'b1;
                                state  <= S_RX_ACK;
                                if (!ptr_set) begin
                                    ptr     <= byte_in;
                                    ptr_set <= 1'b1;
                                end else begin
                                    if (ptr < 8'd4) begin
                                        case (ptr[1:0])
                                            2'd0: reg0_o <= byte_in;
                                            2'd1: reg1_o <= byte_in;
                                            2'd2: reg2_o <= byte_in;
                                            default: reg3_o <= byte_in;
                                        endcase
                                    end
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end

                    S_RX_ACK: begin
                        bitcnt <= 4'd0;
                        if (is_read) state <= S_TX;
                        else         state <= S_RX;
                    end

                    S_TX: begin
                        bitcnt <= bitcnt + 4'd1;
                        if (bitcnt == 4'd7) begin
                            state <= S_TX_ACK;
                        end
                    end

                    S_TX_ACK: begin
                        ptr    <= ptr + 8'd1;
                        bitcnt <= 4'd0;
                        if (sda_f == 1'b0) state <= S_TX;
                        else               state <= S_IDLE;
                    end

                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    S_RX_ACK: sda_o <= ~ack_ok;
                    S_TX:     sda_o <= tx_byte[~bitcnt[2:0]];
                    default:  sda_o <= 1'b1;
                endcase
            end
        end
    end

endmodule
